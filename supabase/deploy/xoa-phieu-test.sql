-- Xoá hẳn các phiếu lập thử trong app (mọi phiếu KHÔNG phải nhập từ dữ liệu cũ, tức legacy_id rỗng).
-- Chỉ dùng trước khi đưa app vào dùng thật. Không hoàn tác được.
-- Bước 1: chạy riêng câu SELECT dưới đây để xem danh sách sẽ xoá.
-- Bước 2: chạy toàn bộ file (bấm Run) để xoá.

select request_no, request_date, status, created_at from public.requests where legacy_id is null order by created_at;

begin;
create temp table _test_ids on commit drop as select id from public.requests where legacy_id is null;
-- nhật ký và lượt duyệt của phiếu test (approval_actions, notifications, request_lines xoá theo cascade)
delete from public.audit_log where request_id in (select id from _test_ids);
delete from public.requests where id in (select id from _test_ids);
delete from public.audit_log where table_name in ('requests', 'request_lines') and request_id in (select id from _test_ids);
-- đặt lại bộ đếm số phiếu về số lớn nhất còn lại (phiếu mới lập sẽ nối tiếp phiếu cũ)
update public.request_counters rc set last_no = coalesce((select max(r.request_no_seq) from public.requests r where r.company_id = rc.company_id), 0);
commit;

select c.name as cong_ty, count(r.id) as so_phieu_con_lai, max(r.request_no_seq) as so_lon_nhat
from public.companies c left join public.requests r on r.company_id = c.id group by c.name order by c.name;
