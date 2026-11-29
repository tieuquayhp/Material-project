#!/bin/sh
# Áp một file migration SQL (đã review/merge trong repo) lên DB "material" trên NAS.
# File BAO-TRI:  dòng 1 = ap-dung-migration, dòng 2 = tên file trong supabase/migrations/
#                (vd 20261130000027_rls_perf.sql)
# Cách làm: sao lưu DB trước → chạy file trong MỘT transaction (psql -1, dừng ngay khi có lỗi:
#           lỗi thì không đổi gì) → báo PostgREST nạp lại schema → ghi vào bao-tri/da-ap-dung.txt.
# Không chạy lại file đã có trong da-ap-dung.txt. Site vẫn chạy trong lúc áp (không dừng app).
set -u
DATA_DIR="${DATA_DIR:-/volume1/docker/material-project-data}"
ARG="${ARG:-}"
DB=material-db
HERE=$(cd "$(dirname "$0")" && pwd)
MIG_DIR="$HERE/../../../supabase/migrations"
DONE="$DATA_DIR/bao-tri/da-ap-dung.txt"
log() { echo "[$(date +%H:%M:%S)] $*"; }

case "$ARG" in
  2[0-9]*_*.sql) ;;
  *) log "dòng 2 của BAO-TRI phải là tên file .sql trong supabase/migrations (nhận: '$ARG')"; exit 2 ;;
esac
F="$MIG_DIR/$ARG"
[ -s "$F" ] || { log "không thấy $F — đã chạy task Cap nhat Material (kéo code mới) chưa?"; exit 3; }
if [ -f "$DONE" ] && grep -q "  $ARG\$" "$DONE"; then
  log "$ARG đã áp dụng trước đó:"; grep "  $ARG\$" "$DONE"; exit 4
fi

log "Sao lưu DB trước khi áp $ARG"
DATA_DIR="$DATA_DIR" sh "$HERE/../backup/backup.sh" || { log "không sao lưu được — dừng, chưa đổi gì"; exit 5; }
tail -n 1 "$DATA_DIR/backup/backup.log"

log "Áp $ARG (một transaction)"
if docker exec -i "$DB" psql -U postgres -d material -1 -v ON_ERROR_STOP=1 -q < "$F"; then
  docker exec -i "$DB" psql -U postgres -d material -qc "notify pgrst, 'reload schema'" >/dev/null 2>&1
  echo "$(date '+%F %T')  $ARG" >> "$DONE"
  log "XONG — đã áp $ARG và nạp lại schema PostgREST"
else
  log "LỖI — transaction đã huỷ, DB giữ nguyên như trước"
  exit 6
fi
