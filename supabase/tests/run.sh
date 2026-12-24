#!/usr/bin/env bash
# Chạy test SQL trên Postgres thường (CI/local không cần Docker).
# Dùng: DB_URL=postgres://... bash supabase/tests/run.sh   (mặc định: sudo -u postgres, DB tạm)
set -euo pipefail
cd "$(dirname "$0")/../.."
DB=mp_test_$$
PSQL=(psql -v ON_ERROR_STOP=1 -q -X)
if [ -z "${DB_URL:-}" ]; then
  sudo -u postgres createdb "$DB"
  trap 'sudo -u postgres dropdb --if-exists "$DB"' EXIT
  run() { sudo -u postgres "${PSQL[@]}" -d "$DB" "$@"; }
else
  run() { "${PSQL[@]}" "$DB_URL" "$@"; }
fi
run -f supabase/bootstrap.sql; run -f supabase/bootstrap.sql
# migration từ 20261130 trở đi (sau khi tự host, spec 003) chạy SAU các file update-*.sql vì có thể ghi đè chúng
late=()
for f in supabase/migrations/*.sql; do
  if [[ "$(basename "$f")" > "20261130" ]]; then late+=("$f"); else run -f "$f"; fi
done
run -f supabase/tests/_grants.sql
run -f supabase/seed.sql
run -f supabase/deploy/update-06-vat-tu.sql; run -f supabase/deploy/update-06-vat-tu.sql
run -f supabase/deploy/update-07-don-dat-hang.sql; run -f supabase/deploy/update-07-don-dat-hang.sql
run -f supabase/deploy/update-09-quan-ly-vat-tu.sql; run -f supabase/deploy/update-09-quan-ly-vat-tu.sql
run -f supabase/deploy/update-10-giay-vao-cong-cap-cho.sql; run -f supabase/deploy/update-10-giay-vao-cong-cap-cho.sql
run -f supabase/deploy/update-11-nguoi-nhan-noi-giao.sql; run -f supabase/deploy/update-11-nguoi-nhan-noi-giao.sql
run -c "do \$\$ begin assert (select count(*) from public.delivery_options) = 2, 'chạy lại không nhân đôi dữ liệu mẫu'; end \$\$"
run -f supabase/deploy/update-12-phan-quyen.sql; run -f supabase/deploy/update-12-phan-quyen.sql
run -f supabase/deploy/update-13-quyen-noi-giao.sql; run -f supabase/deploy/update-13-quyen-noi-giao.sql
run -f supabase/deploy/update-14-luy-ke-vat-tu.sql; run -f supabase/deploy/update-14-luy-ke-vat-tu.sql
run -f supabase/deploy/update-15-nap-tracking.sql; run -f supabase/deploy/update-15-nap-tracking.sql
run -f supabase/deploy/update-16-hop-dong.sql; run -f supabase/deploy/update-16-hop-dong.sql
run -f supabase/deploy/update-17-khoi-luong.sql; run -f supabase/deploy/update-17-khoi-luong.sql
run -f supabase/deploy/update-18-thong-bao.sql; run -f supabase/deploy/update-18-thong-bao.sql
run -f supabase/deploy/update-19-tu-host.sql; run -f supabase/deploy/update-19-tu-host.sql
for f in "${late[@]}"; do run -f "$f"; run -f "$f"; done
# các file test chạy nối tiếp trong cùng một phiên vì dùng chung dữ liệu
cat supabase/tests/_fixtures.sql supabase/tests/rls_requests.test.sql supabase/tests/numbering.test.sql supabase/tests/approval.test.sql supabase/tests/admin.test.sql supabase/tests/attachments.test.sql supabase/tests/purchase_orders.test.sql supabase/tests/gate_passes.test.sql supabase/tests/permissions.test.sql supabase/tests/material_baselines.test.sql supabase/tests/permissions_002.test.sql supabase/tests/tracking_import.test.sql supabase/tests/contracts.test.sql supabase/tests/volume_dashboard.test.sql supabase/tests/notifications.test.sql supabase/tests/self_host.test.sql supabase/tests/request_no_delete.test.sql supabase/tests/van_ban.test.sql supabase/tests/payments.test.sql supabase/tests/quick_add.test.sql | run -t
echo "Tất cả test SQL đạt"
