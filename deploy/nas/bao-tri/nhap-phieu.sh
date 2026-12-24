#!/bin/sh
# Nhập phiếu đề nghị cũ kèm file PDF từ thư mục $DATA_DIR/nhap-phieu/ (người dùng tải lên bằng File Station).
# Thư mục gồm:  import.sql   (sinh bởi scripts/import-legacy.ts + phần gắn file, chạy lại nhiều lần vẫn an toàn)
#               pdf/<mã file>.pdf
# Cách làm: sao lưu DB → chạy import.sql (mỗi phần một transaction, dừng ngay khi có lỗi) → chép các file PDF
#           vào $DATA_DIR/files/attachments/<mã phiếu>/<mã file>.pdf theo bảng attachments (chỉ file đúng chuẩn PDF,
#           không ghi đè file đã có) → đổi tên thư mục thành nhap-phieu-da-nhap-<thời gian> (không xoá gì).
# File BAO-TRI:  dòng 1 = nhap-phieu
set -u
DATA_DIR="${DATA_DIR:-/volume1/docker/material-project-data}"
DB=material-db
HERE=$(cd "$(dirname "$0")" && pwd)
SRC="$DATA_DIR/nhap-phieu"
log() { echo "[$(date +%H:%M:%S)] $*"; }

[ -s "$SRC/import.sql" ] || { log "không thấy $SRC/import.sql — hãy tải thư mục nhap-phieu lên $DATA_DIR"; exit 3; }
[ -d "$SRC/pdf" ] || { log "không thấy thư mục $SRC/pdf"; exit 3; }

log "Sao lưu DB trước khi nhập"
DATA_DIR="$DATA_DIR" sh "$HERE/../backup/backup.sh" || { log "không sao lưu được — dừng, chưa đổi gì"; exit 5; }
tail -n 1 "$DATA_DIR/backup/backup.log"

log "Chạy import.sql"
if ! docker exec -i "$DB" psql -U postgres -d material -v ON_ERROR_STOP=1 -q < "$SRC/import.sql"; then
  log "LỖI khi chạy import.sql — phần đã xong (nếu có) vẫn nằm trong DB, chạy lại an toàn sau khi sửa"
  exit 6
fi

log "Chép file PDF vào kho file"
ok=0; skip=0; bad=0; rm -f "$DATA_DIR/bao-tri/.nhap-phieu-dem"
docker exec -i "$DB" psql -U postgres -d material -At -F '|' -c \
  "select legacy_key, storage_path from public.attachments where legacy_key like 'web:%' and storage_path is not null" |
while IFS='|' read -r key path; do
  fid=${key#web:}
  src="$SRC/pdf/$fid.pdf"
  dst="$DATA_DIR/files/attachments/$path"
  case "$path" in */../*|../*|/*) echo "bỏ qua đường dẫn lạ: $path"; continue ;; esac
  [ -f "$dst" ] && { skip=$((skip+1)); continue; }
  [ -f "$src" ] || { echo "thiếu file nguồn: $fid.pdf"; bad=$((bad+1)); continue; }
  [ "$(head -c 4 "$src")" = "%PDF" ] || { echo "không phải PDF, bỏ qua: $fid.pdf"; bad=$((bad+1)); continue; }
  mkdir -p "$(dirname "$dst")" && cp "$src" "$dst" && ok=$((ok+1))
  echo "$ok $skip $bad" > "$DATA_DIR/bao-tri/.nhap-phieu-dem"
done
read -r ok skip bad < "$DATA_DIR/bao-tri/.nhap-phieu-dem" 2>/dev/null || true
log "Đã chép ${ok:-0} file, đã có sẵn ${skip:-0}, lỗi ${bad:-0}"

mv "$SRC" "$DATA_DIR/nhap-phieu-da-nhap-$(date +%Y%m%d-%H%M%S)"
log "XONG — thư mục nhập đã đổi tên, không xoá"
