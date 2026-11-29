#!/bin/sh
# Khôi phục DB "material" từ một bản sao lưu trong $DATA_DIR/backup (file material-*.dump do backup.sh tạo).
# File BAO-TRI:  dòng 1 = khoi-phuc, dòng 2 = tên file sao lưu (vd material-20261129-212536.dump)
# Cách làm: sao lưu ngay DB hiện tại → dừng rest + app → đổi tên DB hiện tại thành material_truoc_kp_<TS>
#           (giữ lại, không xoá) → tạo DB material mới (ICU en-US) → pg_restore → bật lại app.
# Lỗi ở bất kỳ bước nào sau khi đổi tên: xoá DB mới dở dang, trả tên DB cũ, bật lại app.
# Chỉ khôi phục DB; file đính kèm (files/) khôi phục bằng Hyper Backup nếu cần.
set -u
DATA_DIR="${DATA_DIR:-/volume1/docker/material-project-data}"
TS="${TS:-$(date +%Y%m%d-%H%M%S)}"
ARG="${ARG:-}"
ICU="${ICU_LOCALE:-en-US}"
DB=material-db; OLD="material_truoc_kp_$(echo "$TS" | tr -d -)"
BK="$DATA_DIR/backup"
HERE=$(cd "$(dirname "$0")" && pwd)
log() { echo "[$(date +%H:%M:%S)] $*"; }
q() { docker exec -i "$DB" psql -U postgres -d "${2:-postgres}" -v ON_ERROR_STOP=1 -Atqc "$1"; }
start_app() { docker start material-rest material-project >/dev/null && log "Đã bật lại rest + app"; }

case "$ARG" in
  material-*.dump) ;;
  *) log "dòng 2 của BAO-TRI phải là tên file material-*.dump trong backup/ (nhận: '$ARG')"; exit 2 ;;
esac
F="$BK/$ARG"
[ -s "$F" ] || { log "không thấy $F"; exit 3; }
n=$(docker exec -i "$DB" pg_restore -l < "$F" 2>/dev/null | grep -c 'TABLE DATA') || true
[ "${n:-0}" -gt 0 ] || { log "file sao lưu không đọc được hoặc không có dữ liệu"; exit 4; }
log "Bản sao lưu $ARG: $n bảng có dữ liệu"

log "Sao lưu DB hiện tại trước khi khôi phục"
DATA_DIR="$DATA_DIR" sh "$HERE/../backup/backup.sh" || { log "không sao lưu được DB hiện tại — dừng"; exit 5; }
tail -n 1 "$BK/backup.log"

log "Dừng rest + app (site tạm gián đoạn)"
docker stop material-project material-rest >/dev/null || { start_app; exit 6; }

rollback() {
  log "QUAY LẠI DB trước khi khôi phục"
  q "select pg_terminate_backend(pid) from pg_stat_activity where datname='material' and pid<>pg_backend_pid()" >/dev/null 2>&1
  q "drop database if exists material" >/dev/null 2>&1
  q "alter database $OLD rename to material" && log "Đã trả tên DB cũ"
  start_app
}

log "Đổi tên DB hiện tại → $OLD"
q "select pg_terminate_backend(pid) from pg_stat_activity where datname='material' and pid<>pg_backend_pid()" >/dev/null
q "alter database material rename to $OLD" || { start_app; log "đổi tên lỗi"; exit 7; }

log "Tạo DB material mới (ICU $ICU) và nạp bản sao lưu"
q "create database material with template = template0 encoding = 'UTF8' locale_provider = icu locale = 'C' icu_locale = '$ICU'" || { rollback; exit 8; }
docker exec -i "$DB" pg_restore -U postgres -d material --exit-on-error < "$F" || { rollback; exit 9; }

t=$(q "select count(*) from pg_tables where schemaname='public'" material)
u=$(q "select count(*) from auth.users" material)
log "Đã nạp: $t bảng public, $u tài khoản"

start_app
q "notify pgrst, 'reload schema'" material >/dev/null 2>&1
i=0; ok=0
while [ $i -lt 24 ]; do
  c=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:3000/dang-nhap || true)
  [ "$c" = "200" ] && { ok=1; break; }; i=$((i + 1)); sleep 5
done
[ $ok = 1 ] || { log "app không phản hồi sau khi khôi phục"; docker stop material-project material-rest >/dev/null; rollback; exit 10; }
log "XONG: đã khôi phục từ $ARG; DB trước đó giữ lại tên $OLD"
