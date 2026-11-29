#!/bin/sh
# Chuyển dữ liệu Supabase → Postgres trên NAS; tuỳ chọn chuyển site sang NAS (cutover) hoặc quay lại.
# Chạy bằng DSM Task Scheduler (root). Có thể chạy lại nhiều lần: mỗi lần làm sạch DB NAS rồi chép lại.
# Cần:
#   $DATA_DIR/migrate.env  (người dùng tự tạo, không commit):
#       SRC_DB_URL=postgresql://postgres.<ref>:<mật khẩu>@<host pooler>:5432/postgres
#       SUPABASE_URL=https://<ref>.supabase.co
#       SUPABASE_SERVICE_KEY=<service_role hoặc secret key>
# Chế độ (file đánh dấu trong $DATA_DIR):
#   (không có gì)  chỉ chép dữ liệu song song, site vẫn chạy Supabase
#   CUTOVER        build app mới → dừng app cũ → chép dữ liệu mới nhất → đối soát khớp → bật stack NAS, tạo LIVE
#   ROLLBACK       quay lại app Supabase cũ (image material-project:truoc-003 + compose cũ đã sao lưu)
# Kết quả: $ROOT/runs/<thời gian>/log.txt và report.txt (không chứa bí mật).
set -u
ROOT="${ROOT:-/volume1/docker/material-nasdb}"
DATA_DIR="${DATA_DIR:-/volume1/docker/material-project-data}"
APP="${APP:-/volume1/docker/material-project}"
BK="$DATA_DIR/sao-luu-truoc-003"
BRANCH="${BRANCH:-003-tu-host-postgres}"
URL="https://codeload.github.com/tieuquayhp/Material-project/tar.gz/refs/heads/$BRANCH"

RUN="$ROOT/runs/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$RUN/src"
echo "$RUN" > "$ROOT/latest.txt"
exec > "$RUN/log.txt" 2>&1
fail() { echo "LỖI: $*"; echo "$*" > "$RUN/error.txt"; exit 1; }
log() { echo "[$(date +%H:%M:%S)] $*"; }

# ---- quay lại bản Supabase cũ ----
back_to_old() {
  [ -f "$BK/docker-compose.yml" ] || { echo "không có bản sao lưu compose cũ"; return 1; }
  cd "$APP" || return 1
  docker compose down --remove-orphans || true
  cp -p "$BK/docker-compose.yml" "$APP/docker-compose.yml"
  [ -f "$BK/Dockerfile" ] && cp -p "$BK/Dockerfile" "$APP/Dockerfile"
  rm -f "$APP/.env"
  docker tag material-project:truoc-003 material-project:latest
  docker compose up -d --no-build
}
if [ -f "$DATA_DIR/ROLLBACK" ]; then
  log "QUAY LẠI bản Supabase cũ"
  back_to_old || fail "quay lại thất bại"
  rm -f "$DATA_DIR/ROLLBACK" "$DATA_DIR/LIVE"
  echo 0 > "$RUN/exit"; log "Đã quay lại bản cũ (lưu ý: nếu main đã merge 003, phải revert trên GitHub trước khi task cập nhật chạy)"
  exit 0
fi

# DB NAS đã chạy thật thì không được làm sạch lại
[ -f "$DATA_DIR/LIVE" ] && fail "DB NAS đã dùng thật (có file LIVE) — không chép đè"
CUT=0; [ -f "$DATA_DIR/CUTOVER" ] && CUT=1

cd "$RUN" || exit 1
if command -v curl >/dev/null 2>&1; then curl -fsSL "$URL" -o src.tgz; else wget -qO src.tgz "$URL"; fi
tar xzf src.tgz --strip-components=1 -C src || fail "tải mã nguồn"

DATA_DIR="$DATA_DIR" sh "$RUN/src/deploy/nas/init-secrets.sh" || fail "tạo .env"
[ -f "$DATA_DIR/migrate.env" ] || fail "thiếu $DATA_DIR/migrate.env"
chmod 600 "$DATA_DIR/.env" "$DATA_DIR/migrate.env"
mkdir -p "$DATA_DIR/files"

OLD_STOPPED=0
restore_old_app() { # dùng khi lỗi trước lúc bật stack mới: app cũ vẫn còn nguyên
  docker tag material-project:truoc-003 material-project:latest 2>/dev/null
  [ $OLD_STOPPED = 1 ] && docker start material-project && echo "Đã bật lại app cũ (Supabase)"
}

if [ $CUT = 1 ]; then
  log "CHẾ ĐỘ CHUYỂN SITE"
  [ -f "$RUN/src/docker-compose.yml" ] || fail "mã nguồn thiếu docker-compose.yml gốc"
  grep -q '^TUNNEL_TOKEN=..*' "$DATA_DIR/.env" || fail "thiếu TUNNEL_TOKEN trong .env"
  mkdir -p "$BK"
  if [ ! -f "$BK/docker-compose.yml" ]; then
    cp -p "$APP/docker-compose.yml" "$BK/" || fail "sao lưu compose cũ"
    [ -f "$APP/Dockerfile" ] && cp -p "$APP/Dockerfile" "$BK/"
  fi
  docker image inspect material-project:truoc-003 >/dev/null 2>&1 \
    || docker tag material-project:latest material-project:truoc-003 || fail "giữ image cũ"
  log "Build app mới (site cũ vẫn chạy)"
  cd "$RUN/src" && ln -sfn "$DATA_DIR/.env" .env
  docker compose build material || { restore_old_app; fail "build app mới"; }
  log "Dừng app cũ — site tạm gián đoạn"
  docker stop material-project && OLD_STOPPED=1
fi

# bật db + rest (project riêng) để chép dữ liệu
cd "$RUN/src/deploy/nas" || exit 1
TT=$(sed -n 's/^TUNNEL_TOKEN=//p' "$DATA_DIR/.env")
[ -n "$TT" ] || export TUNNEL_TOKEN=chua-dung
docker compose -p material-nasdb --env-file "$DATA_DIR/.env" up -d db || { restore_old_app; fail "khởi động db"; }

i=0
until [ "$(docker inspect -f '{{.State.Health.Status}}' material-db 2>/dev/null)" = "healthy" ]; do
  i=$((i + 1)); [ $i -gt 120 ] && { restore_old_app; fail "DB không lên sau 10 phút"; }; sleep 5
done
echo "DB NAS sẵn sàng"
docker compose -p material-nasdb --env-file "$DATA_DIR/.env" up -d rest || { restore_old_app; fail "khởi động rest"; }

docker run --rm --network material-nasdb_default \
  --env-file "$DATA_DIR/.env" --env-file "$DATA_DIR/migrate.env" \
  -v "$RUN/src/deploy/nas/migrate:/m:ro" -v "$DATA_DIR/files:/files" -v "$RUN:/out" \
  postgres:17-alpine sh /m/inner.sh
code=$?
[ $code -eq 0 ] || { echo "$code" > "$RUN/exit"; restore_old_app; fail "chuyển dữ liệu lỗi hoặc đối soát còn lệch (mã $code)"; }

if [ $CUT = 1 ]; then
  log "Bật stack NAS chạy thật"
  docker compose -p material-nasdb --env-file "$DATA_DIR/.env" down
  tar xzf "$RUN/src.tgz" --strip-components=1 --no-same-owner -C "$APP" || { restore_old_app; fail "chép mã nguồn vào $APP"; }
  ln -sfn "$DATA_DIR/.env" "$APP/.env"
  cd "$APP" || exit 1
  ok=0
  if docker compose up -d --no-build --remove-orphans; then
    i=0
    while [ $i -lt 36 ]; do
      c=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:3000/dang-nhap || true)
      [ "$c" = "200" ] && { ok=1; break; }
      i=$((i + 1)); sleep 5
    done
  fi
  if [ $ok = 0 ]; then
    docker compose logs --tail 80 material rest db || true
    log "App mới không lên — quay lại bản cũ"
    back_to_old
    echo 1 > "$RUN/exit"; fail "app mới không phản hồi; đã quay lại bản Supabase"
  fi
  date '+%Y-%m-%d %H:%M:%S' > "$DATA_DIR/LIVE"
  rm -f "$DATA_DIR/CUTOVER"
  log "ĐÃ CHUYỂN SITE SANG NAS (trang đăng nhập trả 200)"
fi
echo 0 > "$RUN/exit"
echo "XONG"
