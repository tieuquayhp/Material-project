-- Phân quyền dữ liệu theo đơn vị (FR-022, research R2)

alter table public.requests enable row level security;
alter table public.request_lines enable row level security;
alter table public.request_counters enable row level security;

-- Tạm thời: định nghĩa đầy đủ ở migration duyệt
create or replace function public.is_current_approver(p_request uuid) returns boolean
language sql stable as $$ select false $$;

-- Xem: cùng công ty, hoặc đơn vị xem mọi công ty, hoặc là người duyệt bước hiện tại
create or replace function public.can_view_request(r public.requests) returns boolean
language sql stable security definer set search_path = public as $$
  select auth_sees_all()
      or r.company_id = auth_company()
      or (r.status = 'in_review' and is_current_approver(r.id))
$$;

create policy requests_select on public.requests for select to authenticated
  using (public.can_view_request(requests));

-- Lập phiếu: người lập của đúng công ty mình
create policy requests_insert on public.requests for insert to authenticated
  with check (public.has_role('requester') and company_id = public.auth_company() and status = 'draft');

-- Sửa trực tiếp chỉ khi Nháp; chuyển trạng thái đi qua các hàm duyệt (security definer)
create policy requests_update on public.requests for update to authenticated
  using (status = 'draft' and public.has_role('requester') and company_id = public.auth_company())
  with check (status in ('draft', 'cancelled') and company_id = public.auth_company());

create policy lines_select on public.request_lines for select to authenticated
  using (exists (select 1 from public.requests r where r.id = request_id));
create policy lines_write on public.request_lines for all to authenticated
  using (exists (select 1 from public.requests r where r.id = request_id and r.status = 'draft'
                 and r.company_id = public.auth_company() and public.has_role('requester')))
  with check (exists (select 1 from public.requests r where r.id = request_id and r.status = 'draft'
                 and r.company_id = public.auth_company() and public.has_role('requester')));
