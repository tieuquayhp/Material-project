#!/bin/sh
# Bảo trì Material trên NAS — chạy bằng task DSM "Bao tri Material" (root, chạy tay):
#   sh /volume1/docker/material-project/deploy/nas/bao-tri/run.sh
# Chỉ làm khi có file $DATA_DIR/BAO-TRI chứa TÊN một thao tác trong danh sách dưới đây
# (thao tác nằm trong repo, đã review/merge). Chạy xong file BAO-TRI bị xoá.
# Nhật ký: $DATA_DIR/bao-tri/<thời gian>-<thao tác>.log, kết quả mới nhất: $DATA_DIR/bao-tri/KET-QUA.txt
set -u
DATA_DIR="${DATA_DIR:-/volume1/docker/material-project-data}"
HERE=$(cd "$(dirname "$0")" && pwd)
OUTD="$DATA_DIR/bao-tri"
mkdir -p "$OUTD" && chmod 700 "$OUTD"

[ -f "$DATA_DIR/BAO-TRI" ] || { echo "$(date '+%F %T') không có file BAO-TRI — bỏ qua" > "$OUTD/KET-QUA.txt"; exit 0; }
action=$(head -n1 "$DATA_DIR/BAO-TRI" | tr -cd 'a-z0-9-')
rm -f "$DATA_DIR/BAO-TRI"

case "$action" in
  doi-collation) script="$HERE/doi-collation.sh" ;;
  *) echo "$(date '+%F %T') LỖI: thao tác không hợp lệ '$action'" > "$OUTD/KET-QUA.txt"; exit 1 ;;
esac

ts=$(date +%Y%m%d-%H%M%S)
LOG="$OUTD/$ts-$action.log"
echo "$(date '+%F %T') ĐANG CHẠY $action — xem $(basename "$LOG")" > "$OUTD/KET-QUA.txt"
DATA_DIR="$DATA_DIR" TS="$ts" sh "$script" > "$LOG" 2>&1
code=$?
if [ $code -eq 0 ]; then st="OK"; else st="LỖI (mã $code)"; fi
echo "$(date '+%F %T') $st $action — xem $(basename "$LOG")" > "$OUTD/KET-QUA.txt"
exit $code
