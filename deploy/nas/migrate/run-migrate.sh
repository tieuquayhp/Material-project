#!/bin/sh
# Chuyển dữ liệu Supabase → Postgres trên NAS (chạy song song, CHƯA chuyển site).
# Chạy bằng DSM Task Scheduler (root). Có thể chạy lại nhiều lần: mỗi lần làm sạch DB NAS rồi chép lại.
# Cần:
#   $DATA_DIR/migrate.env  (người dùng tự tạo, không commit):
#       SRC_DB_URL=postgresql://postgres.<ref>:<mật khẩu>@<host pooler>:5432/postgres
#       SUPABASE_URL=https://<ref>.supabase.co
#       SUPABASE_SERVICE_KEY=<service_role hoặc secret key>
# Kết quả: $ROOT/runs/<thời gian>/log.txt và report.txt (không chứa bí mật).
set -u
ROOT="${ROOT:-/volume1/docker/material-nasdb}"
DATA_DIR="${DATA_DIR:-/volume1/docker/material-project-data}"
BRANCH="${BRANCH:-003-tu-host-postgres}"
URL="https://codeload.github.com/tieuquayhp/Material-project/tar.gz/refs/heads/$BRANCH"

RUN="$ROOT/runs/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$RUN/src"
echo "$RUN" > "$ROOT/latest.txt"
exec > "$RUN/log.txt" 2>&1
fail() { echo "LỖI: $*"; echo "$*" > "$RUN/error.txt"; exit 1; }

# DB NAS đã chạy thật thì không được làm sạch lại
[ -f "$DATA_DIR/LIVE" ] && fail "DB NAS đã dùng thật (có file LIVE) — không chép đè"

cd "$RUN" || exit 1
if command -v curl >/dev/null 2>&1; then curl -fsSL "$URL" -o src.tgz; else wget -qO src.tgz "$URL"; fi
tar xzf src.tgz --strip-components=1 -C src || fail "tải mã nguồn"

DATA_DIR="$DATA_DIR" sh "$RUN/src/deploy/nas/init-secrets.sh" || fail "tạo .env"
[ -f "$DATA_DIR/migrate.env" ] || fail "thiếu $DATA_DIR/migrate.env"
chmod 600 "$DATA_DIR/.env" "$DATA_DIR/migrate.env"
mkdir -p "$DATA_DIR/files"

# chỉ bật db + rest; app và tunnel vẫn là bản Supabase đang chạy
cd "$RUN/src/deploy/nas" || exit 1
TT=$(sed -n 's/^TUNNEL_TOKEN=//p' "$DATA_DIR/.env")
[ -n "$TT" ] || export TUNNEL_TOKEN=chua-dung
docker compose -p material-nasdb --env-file "$DATA_DIR/.env" up -d db || fail "khởi động db"

i=0
until [ "$(docker inspect -f '{{.State.Health.Status}}' material-db 2>/dev/null)" = "healthy" ]; do
  i=$((i + 1)); [ $i -gt 120 ] && fail "DB không lên sau 10 phút"; sleep 5
done
echo "DB NAS sẵn sàng"
docker compose -p material-nasdb --env-file "$DATA_DIR/.env" up -d rest || fail "khởi động rest"

docker run --rm --network material-nasdb_default \
  --env-file "$DATA_DIR/.env" --env-file "$DATA_DIR/migrate.env" \
  -v "$RUN/src/deploy/nas/migrate:/m:ro" -v "$DATA_DIR/files:/files" -v "$RUN:/out" \
  postgres:17-alpine sh /m/inner.sh
code=$?
echo "$code" > "$RUN/exit"
[ $code -eq 0 ] || fail "chuyển dữ liệu lỗi (mã $code)"
echo "XONG"
