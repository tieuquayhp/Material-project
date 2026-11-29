#!/bin/sh
# Sao lưu DB Material trên NAS (chạy hằng đêm bằng DSM Task Scheduler, quyền root).
# Task DSM: sh /volume1/docker/material-project/deploy/nas/backup/backup.sh
# - Dump toàn bộ DB (public + auth + storage) dạng custom (-Fc), kiểm tra đọc lại được rồi mới giữ.
# - Giữ $KEEP bản mới nhất (mặc định 14), xoá bản cũ hơn.
# - File đính kèm nằm ở $DATA_DIR/files: sao lưu bằng Hyper Backup cùng thư mục backup/.
# Khôi phục: xem README (mục Vận hành NAS).
set -u
DATA_DIR="${DATA_DIR:-/volume1/docker/material-project-data}"
OUT="${OUT:-$DATA_DIR/backup}"
KEEP="${KEEP:-14}"
DB_CONTAINER="${DB_CONTAINER:-material-db}"

mkdir -p "$OUT" && chmod 700 "$OUT"
LOG="$OUT/backup.log"
ts=$(date +%Y%m%d-%H%M%S)
f="$OUT/material-$ts.dump"
say() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >> "$LOG"; }
fail() { say "LỖI: $*"; rm -f "$f.part"; echo "LỖI $ts: $*" > "$OUT/TRANG-THAI.txt"; exit 1; }

docker exec "$DB_CONTAINER" pg_dump -U postgres -d material -Fc > "$f.part" 2>> "$LOG" || fail "pg_dump thất bại"
[ -s "$f.part" ] || fail "file dump rỗng"
# đọc lại mục lục để chắc file dump dùng được
n=$(docker exec -i "$DB_CONTAINER" pg_restore -l < "$f.part" 2>> "$LOG" | grep -c 'TABLE DATA') || fail "không đọc lại được file dump"
[ "$n" -gt 0 ] || fail "file dump không có dữ liệu bảng"
mv "$f.part" "$f" && chmod 600 "$f"
say "OK $(basename "$f") $(wc -c < "$f") byte, $n bảng có dữ liệu"

# giữ $KEEP bản mới nhất
ls -1t "$OUT"/material-*.dump 2>/dev/null | tail -n +"$((KEEP + 1))" | while read -r old; do
  rm -f "$old" && say "xoá bản cũ $(basename "$old")"
done
echo "OK $ts — $(basename "$f"), $n bảng có dữ liệu, giữ $KEEP bản" > "$OUT/TRANG-THAI.txt"
