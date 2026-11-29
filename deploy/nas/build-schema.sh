#!/usr/bin/env bash
# Gộp toàn bộ schema thành một file để Postgres trên NAS tự chạy khi khởi tạo lần đầu (spec 003).
# Thứ tự giống supabase/tests/run.sh (đã được kiểm thử trên Postgres thường).
# Dùng: bash deploy/nas/build-schema.sh  → deploy/nas/initdb/10-schema.sql
set -euo pipefail
cd "$(dirname "$0")/../.."
out=deploy/nas/initdb/10-schema.sql
mkdir -p "$(dirname "$out")"
# migration từ 20261130 trở đi (sau spec 003) đặt SAU các file update-*.sql (giống supabase/tests/run.sh)
early=(); late=()
for f in supabase/migrations/*.sql; do
  if [[ "$(basename "$f")" > "20261130" ]]; then late+=("$f"); else early+=("$f"); fi
done
files=(supabase/bootstrap.sql "${early[@]}" supabase/seed.sql)
for n in 06-vat-tu 07-don-dat-hang 09-quan-ly-vat-tu 10-giay-vao-cong-cap-cho 11-nguoi-nhan-noi-giao 12-phan-quyen \
         13-quyen-noi-giao 14-luy-ke-vat-tu 15-nap-tracking 16-hop-dong 17-khoi-luong 18-thong-bao 19-tu-host; do
  files+=("supabase/deploy/update-$n.sql")
done
files+=("${late[@]}")
{
  echo "-- SINH TỰ ĐỘNG bởi deploy/nas/build-schema.sh — không sửa tay."
  echo "\\set ON_ERROR_STOP on"
  for f in "${files[@]}"; do echo; echo "-- ===== $f ====="; cat "$f"; done
} > "$out"
echo "Đã ghi $out ($(wc -l < "$out") dòng)"
