-- Dựng toàn bộ cơ sở dữ liệu trên Supabase: dán vào SQL Editor và bấm Run (chạy 1 lần trên project mới).
-- Sinh từ supabase/migrations/*.sql + supabase/seed.sql

-- ===== supabase/migrations/20261128000001_catalog.sql =====
-- Danh mục: công ty đề nghị, đơn vị, hạng mục, vật tư, nhà cung cấp (data-model.md)

create table public.companies (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,                       -- TV | VD | MT
  name text not null,
  number_suffix text not null,                     -- TV | BĐVĐ | BĐMT
  number_aliases text[] not null default '{}',
  number_format text not null default '{n}/{suffix}',
  reset_yearly boolean not null default false,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.units (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  company_id uuid references public.companies(id), -- null: BDCC / BĐH / phòng TCT
  sees_all_companies boolean not null default false,
  created_at timestamptz not null default now()
);

create table public.work_items (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  aliases text[] not null default '{}',
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.materials (
  id uuid primary key default gen_random_uuid(),
  code text unique,
  name text not null,
  unit text not null,
  "group" text,
  is_steel boolean not null default false,
  steel_length_m numeric check (steel_length_m is null or steel_length_m > 0),
  steel_unit_weight numeric check (steel_unit_weight is null or steel_unit_weight > 0),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.suppliers (
  id uuid primary key default gen_random_uuid(),
  code text unique,
  name text not null,
  tax_code text,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

-- ===== supabase/migrations/20261128000002_profiles.sql =====
-- Người dùng & hàm trợ giúp phân quyền (research R2)

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null default '',
  position text not null default '',
  unit_id uuid references public.units(id),
  roles text[] not null default '{viewer}'
    check (roles <@ array['viewer','requester','approver','admin']::text[]),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create or replace function public.auth_unit() returns uuid
language sql stable security definer set search_path = public as $$
  select unit_id from profiles where id = auth.uid() and is_active
$$;

create or replace function public.auth_company() returns uuid
language sql stable security definer set search_path = public as $$
  select u.company_id from profiles p join units u on u.id = p.unit_id where p.id = auth.uid() and p.is_active
$$;

create or replace function public.auth_sees_all() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select u.sees_all_companies or 'admin' = any(p.roles)
                   from profiles p left join units u on u.id = p.unit_id
                   where p.id = auth.uid() and p.is_active), false)
$$;

create or replace function public.has_role(r text) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select r = any(roles) or 'admin' = any(roles) from profiles where id = auth.uid() and is_active), false)
$$;

-- Tạo profile khi có tài khoản mới
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into profiles (id, full_name) values (new.id, coalesce(new.raw_user_meta_data->>'full_name', ''));
  return new;
end $$;

create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

alter table public.profiles enable row level security;
create policy profiles_read on public.profiles for select to authenticated using (true);
create policy profiles_admin on public.profiles for all to authenticated using (public.has_role('admin')) with check (public.has_role('admin'));

-- Danh mục: ai đăng nhập cũng đọc được, chỉ quản trị sửa
do $$
declare t text;
begin
  foreach t in array array['companies','units','work_items','materials','suppliers'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy %I on public.%I for select to authenticated using (true)', t || '_read', t);
    execute format('create policy %I on public.%I for all to authenticated using (public.has_role(''admin'')) with check (public.has_role(''admin''))', t || '_admin', t);
  end loop;
end $$;

-- ===== supabase/migrations/20261128000003_requests.sql =====
-- Phiếu đề nghị, dòng vật tư, bộ đếm số phiếu (data-model.md)

create type public.form_type as enum ('steel', 'other');
create type public.request_status as enum ('draft', 'in_review', 'approved', 'ordered', 'delivered', 'cancelled');

create table public.requests (
  id uuid primary key default gen_random_uuid(),
  form_type public.form_type not null,
  company_id uuid not null references public.companies(id),
  request_no text not null,
  request_no_seq int not null check (request_no_seq > 0),
  request_no_variant text not null default '',   -- "A" trong "4A/TV" (dữ liệu cũ)
  legacy_no text,
  legacy_id text unique,
  request_date date not null,
  round_label text not null default '',
  work_item_id uuid references public.work_items(id),
  requester_name text not null default '',
  requester_position text not null default '',
  addressees text[] not null default '{}',
  delivery_place text not null default '',
  receiver_name text not null default '',
  debit_company_text text not null default '',
  expected_date date,
  delivered_date date,
  note text not null default '',
  status public.request_status not null default 'draft',
  workflow_id uuid,                               -- FK thêm ở migration duyệt
  current_step_order int,
  return_reason text,
  cancelled_at timestamptz,
  cancelled_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  created_by uuid references auth.users(id) default auth.uid(),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id),
  unique (company_id, request_no_seq, request_no_variant)
);
create index requests_company_date on public.requests (company_id, request_date desc);
create index requests_status on public.requests (status);

create table public.request_lines (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.requests(id) on delete cascade,
  line_no int not null,
  material_id uuid references public.materials(id),
  name text not null,
  unit text not null default '',
  qty_requested numeric check (qty_requested is null or qty_requested >= 0),
  qty_approved numeric check (qty_approved is null or qty_approved >= 0),
  spec_text text not null default '',
  purpose text not null default '',
  needed_date date,
  design_qty_t numeric,
  bar_length_m numeric check (bar_length_m is null or bar_length_m > 0),
  unit_weight numeric check (unit_weight is null or unit_weight > 0),
  kg_requested numeric generated always as (round(qty_requested * unit_weight * bar_length_m)) stored,
  kg_approved numeric generated always as (round(qty_approved * unit_weight * bar_length_m)) stored,
  stock_pcs numeric,
  stock_kg numeric,
  prev_pcs numeric,
  prev_kg numeric,
  free_text boolean not null default false,
  unique (request_id, line_no),
  constraint approved_le_requested check (qty_approved is null or qty_requested is null or qty_approved <= qty_requested)
);

create table public.request_counters (
  company_id uuid not null references public.companies(id),
  year int not null,                               -- 0 khi công ty không đánh lại số theo năm
  last_no int not null default 0,
  primary key (company_id, year)
);

create or replace function public.touch_updated() returns trigger language plpgsql as $$
begin
  new.updated_at := now();
  new.updated_by := auth.uid();
  return new;
end $$;
create trigger requests_touch before update on public.requests for each row execute function public.touch_updated();

-- ===== supabase/migrations/20261128000004_audit.sql =====
-- Nhật ký thay đổi bất biến (constitution II, FR-009)

create table public.audit_log (
  id bigint generated always as identity primary key,
  table_name text not null,
  row_id uuid not null,
  request_id uuid,
  action text not null check (action in ('insert','update','status_change','cancel','delete')),
  actor_id uuid default auth.uid(),
  at timestamptz not null default now(),
  old jsonb,
  new jsonb
);
create index audit_request on public.audit_log (request_id, at);

create or replace function public.audit_row() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  act text := lower(tg_op);
  rid uuid;
  o jsonb := case when tg_op <> 'INSERT' then to_jsonb(old) end;
  n jsonb := case when tg_op <> 'DELETE' then to_jsonb(new) end;
begin
  if tg_op = 'UPDATE' then
    if o = n then return new; end if;
    if tg_table_name = 'requests' and o->>'status' is distinct from n->>'status' then
      act := case when n->>'status' = 'cancelled' then 'cancel' else 'status_change' end;
    end if;
  end if;
  rid := case when tg_table_name = 'requests' then coalesce(n, o)->>'id' else coalesce(n, o)->>'request_id' end;
  insert into audit_log (table_name, row_id, request_id, action, old, new)
  values (tg_table_name, (coalesce(n, o)->>'id')::uuid, rid, act, o, n);
  return coalesce(new, old);
end $$;

create trigger requests_audit after insert or update or delete on public.requests
  for each row execute function public.audit_row();
create trigger request_lines_audit after insert or update or delete on public.request_lines
  for each row execute function public.audit_row();

alter table public.audit_log enable row level security;
-- chỉ đọc, theo quyền xem phiếu; không có policy insert/update/delete cho người dùng
create policy audit_read on public.audit_log for select to authenticated
  using (request_id is null and public.has_role('admin')
         or exists (select 1 from public.requests r where r.id = audit_log.request_id));

-- ===== supabase/migrations/20261128000005_requests_rls.sql =====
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

-- ===== supabase/migrations/20261128000006_numbering.sql =====
-- Cấp số phiếu không trùng (research R4)

create or replace function public.format_request_no(p_company uuid, p_seq int, p_variant text default '')
returns text language sql stable as $$
  select replace(replace(c.number_format, '{n}', p_seq::text || coalesce(p_variant, '')), '{suffix}', c.number_suffix)
  from public.companies c where c.id = p_company
$$;

-- Xem trước số tiếp theo (không giữ số)
create or replace function public.peek_request_no(p_company uuid, p_date date default current_date)
returns table (seq int, request_no text) language sql stable security definer set search_path = public as $$
  select coalesce(max(r.request_no_seq), 0) + 1,
         format_request_no(p_company, coalesce(max(r.request_no_seq), 0) + 1)
  from requests r join companies c on c.id = r.company_id
  where r.company_id = p_company
    and (not c.reset_yearly or extract(year from r.request_date) = extract(year from p_date))
$$;

-- Cấp số khi lưu: khoá dòng bộ đếm nên hai người lưu cùng lúc nhận hai số khác nhau
create or replace function public.next_request_no(p_company uuid, p_date date default current_date)
returns table (seq int, request_no text) language plpgsql security definer set search_path = public as $$
declare
  y int;
  start_no int;
  n int;
begin
  select case when reset_yearly then extract(year from p_date)::int else 0 end into y
  from companies where id = p_company;
  if not found then raise exception 'Công ty không tồn tại' using errcode = 'P0002'; end if;

  -- khởi tạo bộ đếm từ số lớn nhất hiện có (dữ liệu cũ nhập vào)
  select coalesce(max(request_no_seq), 0) into start_no from requests
  where company_id = p_company and (y = 0 or extract(year from request_date) = y);
  insert into request_counters (company_id, year, last_no) values (p_company, y, start_no)
  on conflict (company_id, year) do nothing;

  update request_counters set last_no = greatest(last_no, start_no) + 1
  where company_id = p_company and year = y
  returning last_no into n;
  return query select n, format_request_no(p_company, n);
end $$;

-- Trigger: phiếu mới không có số → tự cấp
create or replace function public.assign_request_no() returns trigger
language plpgsql security definer set search_path = public as $$
declare s int; rn text;
begin
  if new.request_no_seq is null or new.request_no_seq = 0 then
    select seq, request_no into s, rn from next_request_no(new.company_id, new.request_date);
    new.request_no_seq := s;
    new.request_no := rn;
  elsif new.request_no is null or new.request_no = '' then
    new.request_no := format_request_no(new.company_id, new.request_no_seq, new.request_no_variant);
  end if;
  return new;
end $$;

alter table public.requests alter column request_no drop not null;
alter table public.requests alter column request_no_seq drop not null;
alter table public.requests alter column request_no_seq set default 0;
alter table public.requests drop constraint requests_request_no_seq_check;
create trigger requests_assign_no before insert on public.requests
  for each row execute function public.assign_request_no();
alter table public.requests add constraint request_no_present check (request_no is not null and request_no_seq > 0) not valid;

-- ===== supabase/migrations/20261128000007_approval.sql =====
-- Quy trình duyệt cấu hình được (research R3, FR-007)

create table public.approval_workflows (
  id uuid primary key default gen_random_uuid(),
  company_id uuid references public.companies(id),   -- null = mọi công ty
  form_type public.form_type,                         -- null = mọi loại phiếu
  name text not null,
  version int not null default 1,
  is_active boolean not null default true,            -- chỉ một phiên bản active cho mỗi (company, form_type)
  created_at timestamptz not null default now(),
  created_by uuid references auth.users(id) default auth.uid()
);
create unique index approval_workflows_active
  on public.approval_workflows (company_id, form_type) nulls not distinct
  where is_active;

create table public.approval_steps (
  id uuid primary key default gen_random_uuid(),
  workflow_id uuid not null references public.approval_workflows(id) on delete cascade,
  step_order int not null check (step_order > 0),
  name text not null,
  assignee_user_id uuid references auth.users(id),
  -- vai trò theo đơn vị: unit_id + role 'approver'; null unit = đơn vị của công ty lập phiếu
  assignee_unit_id uuid references public.units(id),
  assignee_same_company boolean not null default false,
  can_edit_approved_qty boolean not null default false,
  comment_only boolean not null default false,
  signature_key text,                                 -- khoá chữ ký trong map Excel
  unique (workflow_id, step_order),
  check (assignee_user_id is not null or assignee_unit_id is not null or assignee_same_company)
);

create table public.approval_actions (
  id bigint generated always as identity primary key,
  request_id uuid not null references public.requests(id) on delete cascade,
  step_order int,
  step_name text,
  actor_id uuid not null default auth.uid() references auth.users(id),
  action text not null check (action in ('submit','approve','return','comment','reassign')),
  comment text not null default '',
  qty_changes jsonb,
  at timestamptz not null default now()
);
create index approval_actions_request on public.approval_actions (request_id, at);

create table public.step_delegations (
  id uuid primary key default gen_random_uuid(),
  from_user uuid not null references auth.users(id),
  to_user uuid not null references auth.users(id),
  valid_from date not null default current_date,
  valid_to date
);

create table public.notifications (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id),
  request_id uuid references public.requests(id) on delete cascade,
  kind text not null,
  read_at timestamptz,
  created_at timestamptz not null default now()
);

alter table public.requests add constraint requests_workflow_fk foreign key (workflow_id) references public.approval_workflows(id);

-- Người dùng u có được duyệt bước s của phiếu thuộc công ty c không?
create or replace function public.user_can_act_step(u uuid, s public.approval_steps, c uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from profiles p left join units un on un.id = p.unit_id
    where p.is_active and 'approver' = any(p.roles)
      and (p.id = u or p.id in (select from_user from step_delegations d
                                where d.to_user = u and current_date between d.valid_from and coalesce(d.valid_to, current_date)))
      and (s.assignee_user_id = p.id
           or (s.assignee_user_id is null and s.assignee_unit_id = p.unit_id)
           or (s.assignee_user_id is null and s.assignee_unit_id is null and s.assignee_same_company and un.company_id = c))
  )
$$;

create or replace function public.is_current_approver(p_request uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from requests r join approval_steps s on s.workflow_id = r.workflow_id and s.step_order = r.current_step_order
    where r.id = p_request and r.status = 'in_review' and user_can_act_step(auth.uid(), s, r.company_id)
  )
$$;

-- Chọn quy trình cụ thể nhất: (công ty + loại) → (công ty) → (loại) → mặc định
create or replace function public.pick_workflow(p_company uuid, p_form public.form_type) returns uuid
language sql stable security definer set search_path = public as $$
  select id from approval_workflows
  where is_active and (company_id = p_company or company_id is null) and (form_type = p_form or form_type is null)
  order by (company_id is not null) desc, (form_type is not null) desc
  limit 1
$$;

create or replace function public.notify_step(p_request uuid) returns void
language sql security definer set search_path = public as $$
  insert into notifications (user_id, request_id, kind)
  select p.id, r.id, 'pending_approval'
  from requests r join approval_steps s on s.workflow_id = r.workflow_id and s.step_order = r.current_step_order
  join profiles p on user_can_act_step(p.id, s, r.company_id)
  where r.id = p_request
$$;

-- Gửi duyệt
create or replace function public.submit_request(p_request uuid) returns public.requests
language plpgsql security definer set search_path = public as $$
declare r requests; wf uuid; first_step int;
begin
  select * into r from requests where id = p_request for update;
  if not found or not (r.company_id = auth_company() and has_role('requester')) then
    raise exception 'NOT_ALLOWED' using errcode = '42501';
  end if;
  if r.status <> 'draft' then raise exception 'NOT_EDITABLE' using errcode = 'P0001'; end if;
  if not exists (select 1 from request_lines where request_id = p_request) then
    raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Phiếu chưa có dòng vật tư';
  end if;
  wf := pick_workflow(r.company_id, r.form_type);
  select min(step_order) into first_step from approval_steps where workflow_id = wf;
  if wf is null or first_step is null then raise exception 'NO_WORKFLOW' using errcode = 'P0001'; end if;

  -- chụp luỹ kế thép kỳ trước tại thời điểm gửi duyệt (research R5)
  if r.form_type = 'steel' then
    update request_lines l set
      prev_pcs = coalesce(c.pcs, 0), prev_kg = coalesce(c.kg, 0)
    from (
      select l2.id, sum(coalesce(o.qty_approved, o.qty_requested)) pcs, sum(coalesce(o.kg_approved, o.kg_requested)) kg
      from request_lines l2
      left join request_lines o on o.material_id = l2.material_id and o.request_id <> l2.request_id
      left join requests orq on orq.id = o.request_id
      where l2.request_id = p_request and l2.material_id is not null
        and (o.id is null or (orq.company_id = r.company_id and orq.work_item_id is not distinct from r.work_item_id
             and orq.form_type = 'steel' and orq.status in ('approved','ordered','delivered') and orq.request_date <= r.request_date))
      group by l2.id
    ) c where c.id = l.id;
  end if;

  update requests set status = 'in_review', workflow_id = wf, current_step_order = first_step, return_reason = null
  where id = p_request returning * into r;
  insert into approval_actions (request_id, step_order, step_name, action) values (p_request, null, null, 'submit');
  perform notify_step(p_request);
  return r;
end $$;

-- Duyệt bước hiện tại; p_qty: {"<line_id>": số duyệt}
create or replace function public.approve_request(p_request uuid, p_comment text default '', p_qty jsonb default null)
returns public.requests
language plpgsql security definer set search_path = public as $$
declare r requests; s approval_steps; nxt int; k text;
begin
  select * into r from requests where id = p_request for update;
  if not found or r.status <> 'in_review' then raise exception 'NOT_EDITABLE' using errcode = 'P0001'; end if;
  select * into s from approval_steps where workflow_id = r.workflow_id and step_order = r.current_step_order;
  if not user_can_act_step(auth.uid(), s, r.company_id) then raise exception 'NOT_ASSIGNEE' using errcode = '42501'; end if;

  if p_qty is not null and p_qty <> '{}'::jsonb then
    if not s.can_edit_approved_qty then raise exception 'NOT_ALLOWED' using errcode = '42501', detail = 'Bước này không được sửa số lượng duyệt'; end if;
    for k in select jsonb_object_keys(p_qty) loop
      update request_lines set qty_approved = (p_qty->>k)::numeric
      where id = k::uuid and request_id = p_request
        and (qty_requested is null or (p_qty->>k)::numeric <= qty_requested);
      if not found then raise exception 'QTY_EXCEEDS_REQUESTED' using errcode = 'P0001'; end if;
    end loop;
  end if;

  insert into approval_actions (request_id, step_order, step_name, action, comment, qty_changes)
  values (p_request, s.step_order, s.name, case when s.comment_only then 'comment' else 'approve' end, coalesce(p_comment, ''), p_qty);

  select min(step_order) into nxt from approval_steps where workflow_id = r.workflow_id and step_order > s.step_order;
  if nxt is null then
    -- bước cuối: dòng chưa có số duyệt lấy bằng số yêu cầu
    update request_lines set qty_approved = qty_requested where request_id = p_request and qty_approved is null;
    update requests set status = 'approved', current_step_order = null where id = p_request returning * into r;
  else
    update requests set current_step_order = nxt where id = p_request returning * into r;
    perform notify_step(p_request);
  end if;
  return r;
end $$;

-- Trả lại: phiếu về Nháp kèm lý do
create or replace function public.return_request(p_request uuid, p_reason text) returns public.requests
language plpgsql security definer set search_path = public as $$
declare r requests; s approval_steps;
begin
  if coalesce(trim(p_reason), '') = '' then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Cần nhập lý do trả lại'; end if;
  select * into r from requests where id = p_request for update;
  if not found or r.status <> 'in_review' then raise exception 'NOT_EDITABLE' using errcode = 'P0001'; end if;
  select * into s from approval_steps where workflow_id = r.workflow_id and step_order = r.current_step_order;
  if not user_can_act_step(auth.uid(), s, r.company_id) then raise exception 'NOT_ASSIGNEE' using errcode = '42501'; end if;
  insert into approval_actions (request_id, step_order, step_name, action, comment) values (p_request, s.step_order, s.name, 'return', p_reason);
  update requests set status = 'draft', current_step_order = null, return_reason = p_reason where id = p_request returning * into r;
  insert into notifications (user_id, request_id, kind) select created_by, id, 'returned' from requests where id = p_request and created_by is not null;
  return r;
end $$;

-- Lưu quy trình mới thành phiên bản mới; phiếu đang duyệt giữ workflow_id cũ
create or replace function public.save_workflow(p_company uuid, p_form public.form_type, p_name text, p_steps jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare old_id uuid; old_ver int; new_id uuid;
begin
  if not has_role('admin') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  select id, version into old_id, old_ver from approval_workflows
  where is_active and company_id is not distinct from p_company and form_type is not distinct from p_form;
  update approval_workflows set is_active = false where id = old_id;
  insert into approval_workflows (company_id, form_type, name, version) values (p_company, p_form, p_name, coalesce(old_ver, 0) + 1)
  returning id into new_id;
  insert into approval_steps (workflow_id, step_order, name, assignee_user_id, assignee_unit_id, assignee_same_company,
                              can_edit_approved_qty, comment_only, signature_key)
  select new_id, (e->>'step_order')::int, e->>'name', nullif(e->>'assignee_user_id','')::uuid, nullif(e->>'assignee_unit_id','')::uuid,
         coalesce((e->>'assignee_same_company')::boolean, false), coalesce((e->>'can_edit_approved_qty')::boolean, false),
         coalesce((e->>'comment_only')::boolean, false), e->>'signature_key'
  from jsonb_array_elements(p_steps) e;
  return new_id;
end $$;

alter table public.approval_workflows enable row level security;
alter table public.approval_steps enable row level security;
alter table public.approval_actions enable row level security;
alter table public.step_delegations enable row level security;
alter table public.notifications enable row level security;
create policy wf_read on public.approval_workflows for select to authenticated using (true);
create policy steps_read on public.approval_steps for select to authenticated using (true);
create policy actions_read on public.approval_actions for select to authenticated
  using (exists (select 1 from public.requests r where r.id = request_id));
create policy deleg_admin on public.step_delegations for all to authenticated using (public.has_role('admin')) with check (public.has_role('admin'));
create policy notif_own on public.notifications for select to authenticated using (user_id = auth.uid());
create policy notif_read on public.notifications for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

revoke execute on function public.save_workflow, public.submit_request, public.approve_request, public.return_request from anon, public;
grant execute on function public.save_workflow, public.submit_request, public.approve_request, public.return_request to authenticated;

-- ===== supabase/migrations/20261128000008_request_rpc.sql =====
-- Lưu phiếu + dòng vật tư trong một transaction; quản trị được lập phiếu cho mọi công ty.

-- Quyền lập/sửa phiếu của công ty c
create or replace function public.can_write_company(c uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select (has_role('requester') and c = auth_company()) or has_role('admin')
$$;

drop policy if exists requests_insert on public.requests;
create policy requests_insert on public.requests for insert to authenticated
  with check (public.can_write_company(company_id) and status = 'draft');

drop policy if exists requests_update on public.requests;
create policy requests_update on public.requests for update to authenticated
  using (status = 'draft' and public.can_write_company(company_id))
  with check (status in ('draft', 'cancelled') and public.can_write_company(company_id));

drop policy if exists lines_write on public.request_lines;
create policy lines_write on public.request_lines for all to authenticated
  using (exists (select 1 from public.requests r where r.id = request_id and r.status = 'draft' and public.can_write_company(r.company_id)))
  with check (exists (select 1 from public.requests r where r.id = request_id and r.status = 'draft' and public.can_write_company(r.company_id)));

-- p: { request: {...cột requests}, lines: [{...cột request_lines}] } — chạy với quyền người gọi (RLS áp dụng)
create or replace function public.save_request(p_id uuid, p jsonb) returns public.requests
language plpgsql security invoker set search_path = public as $$
declare r requests; q jsonb := p->'request';
begin
  if p_id is null then
    insert into requests (form_type, company_id, request_date, round_label, work_item_id, requester_name, requester_position,
                          addressees, delivery_place, receiver_name, debit_company_text, expected_date, note)
    values ((q->>'form_type')::form_type, (q->>'company_id')::uuid, (q->>'request_date')::date, coalesce(q->>'round_label', ''),
            nullif(q->>'work_item_id', '')::uuid, coalesce(q->>'requester_name', ''), coalesce(q->>'requester_position', ''),
            coalesce(array(select jsonb_array_elements_text(q->'addressees')), '{}'), coalesce(q->>'delivery_place', ''),
            coalesce(q->>'receiver_name', ''), coalesce(q->>'debit_company_text', ''), nullif(q->>'expected_date', '')::date,
            coalesce(q->>'note', ''))
    returning * into r;
  else
    update requests set
      request_date = (q->>'request_date')::date, round_label = coalesce(q->>'round_label', ''),
      work_item_id = nullif(q->>'work_item_id', '')::uuid, requester_name = coalesce(q->>'requester_name', ''),
      requester_position = coalesce(q->>'requester_position', ''),
      addressees = coalesce(array(select jsonb_array_elements_text(q->'addressees')), '{}'),
      delivery_place = coalesce(q->>'delivery_place', ''), receiver_name = coalesce(q->>'receiver_name', ''),
      debit_company_text = coalesce(q->>'debit_company_text', ''), expected_date = nullif(q->>'expected_date', '')::date,
      note = coalesce(q->>'note', '')
    where id = p_id and status = 'draft'
    returning * into r;
    if not found then raise exception 'NOT_EDITABLE' using errcode = 'P0001'; end if;
    delete from request_lines where request_id = p_id;
  end if;

  insert into request_lines (request_id, line_no, material_id, name, unit, qty_requested, spec_text, purpose, needed_date,
                             design_qty_t, bar_length_m, unit_weight, stock_pcs, stock_kg)
  select r.id, ord::int, nullif(l->>'material_id', '')::uuid, l->>'name', coalesce(l->>'unit', ''), (l->>'qty_requested')::numeric,
         coalesce(l->>'spec_text', ''), coalesce(l->>'purpose', ''), nullif(l->>'needed_date', '')::date,
         nullif(l->>'design_qty_t', '')::numeric, nullif(l->>'bar_length_m', '')::numeric, nullif(l->>'unit_weight', '')::numeric,
         nullif(l->>'stock_pcs', '')::numeric, nullif(l->>'stock_kg', '')::numeric
  from jsonb_array_elements(p->'lines') with ordinality as t(l, ord);
  return r;
end $$;

create or replace function public.cancel_request(p_id uuid, p_reason text) returns public.requests
language plpgsql security invoker set search_path = public as $$
declare r requests;
begin
  update requests set status = 'cancelled', cancelled_at = now(), cancelled_by = auth.uid(),
    note = trim(both from note || E'\nLý do huỷ: ' || coalesce(p_reason, ''))
  where id = p_id and status = 'draft' returning * into r;
  if not found then raise exception 'NOT_EDITABLE' using errcode = 'P0001'; end if;
  return r;
end $$;

-- submit_request: cho phép quản trị gửi duyệt phiếu của mọi công ty
create or replace function public.submit_request(p_request uuid) returns public.requests
language plpgsql security definer set search_path = public as $$
declare r requests; wf uuid; first_step int;
begin
  select * into r from requests where id = p_request for update;
  if not found or not can_write_company(r.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if r.status <> 'draft' then raise exception 'NOT_EDITABLE' using errcode = 'P0001'; end if;
  if not exists (select 1 from request_lines where request_id = p_request) then
    raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Phiếu chưa có dòng vật tư';
  end if;
  wf := pick_workflow(r.company_id, r.form_type);
  select min(step_order) into first_step from approval_steps where workflow_id = wf;
  if wf is null or first_step is null then raise exception 'NO_WORKFLOW' using errcode = 'P0001'; end if;

  if r.form_type = 'steel' then
    update request_lines l set prev_pcs = coalesce(c.pcs, 0), prev_kg = coalesce(c.kg, 0)
    from (
      select l2.id, sum(coalesce(o.qty_approved, o.qty_requested)) pcs, sum(coalesce(o.kg_approved, o.kg_requested)) kg
      from request_lines l2
      left join lateral (
        select o.* from request_lines o join requests orq on orq.id = o.request_id
        where o.request_id <> l2.request_id
          and (o.material_id = l2.material_id or (l2.material_id is null and lower(trim(o.name)) = lower(trim(l2.name))))
          and orq.company_id = r.company_id and orq.work_item_id is not distinct from r.work_item_id
          and orq.form_type = 'steel' and orq.status in ('approved','ordered','delivered') and orq.request_date <= r.request_date
      ) o on true
      where l2.request_id = p_request
      group by l2.id
    ) c where c.id = l.id;
  end if;

  update requests set status = 'in_review', workflow_id = wf, current_step_order = first_step, return_reason = null
  where id = p_request returning * into r;
  insert into approval_actions (request_id, step_order, step_name, action) values (p_request, null, null, 'submit');
  perform notify_step(p_request);
  return r;
end $$;

-- Danh sách phiếu đang chờ người gọi duyệt
create or replace function public.my_pending_requests() returns setof public.requests
language sql stable security definer set search_path = public as $$
  select r.* from requests r
  join approval_steps s on s.workflow_id = r.workflow_id and s.step_order = r.current_step_order
  where r.status = 'in_review' and user_can_act_step(auth.uid(), s, r.company_id)
  order by r.request_date
$$;

grant execute on function public.save_request, public.cancel_request, public.submit_request, public.my_pending_requests to authenticated;

-- ===== supabase/migrations/20261128000009_admin_users.sql =====
-- Quản trị người dùng trong app (không cần khoá service_role trên Vercel)
-- Các hàm chạy SECURITY DEFINER và tự kiểm tra quyền admin.

create or replace function public.admin_list_users()
returns table (id uuid, email text, full_name text, "position" text, unit_id uuid, roles text[], is_active boolean, last_sign_in_at timestamptz)
language plpgsql stable security definer set search_path = public, auth as $$
begin
  if not has_role('admin') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  return query
    select p.id, u.email::text, p.full_name, p.position, p.unit_id, p.roles, p.is_active, u.last_sign_in_at
    from profiles p join auth.users u on u.id = p.id
    order by p.full_name, u.email;
end $$;

-- Tạo tài khoản đăng nhập bằng email + mật khẩu (đã xác nhận email), kèm hồ sơ
create or replace function public.admin_create_user(p_email text, p_password text, p_full_name text, p_position text,
                                                    p_unit uuid, p_roles text[])
returns uuid language plpgsql security definer set search_path = public, auth, extensions as $$
declare uid uuid := gen_random_uuid(); e text := lower(trim(p_email));
begin
  if not has_role('admin') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if e !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Email không hợp lệ'; end if;
  if length(coalesce(p_password, '')) < 8 then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Mật khẩu cần ít nhất 8 ký tự'; end if;
  if exists (select 1 from auth.users where lower(email) = e) then raise exception 'DUPLICATE_EMAIL' using errcode = 'P0001'; end if;

  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, email_change, email_change_token_new, recovery_token)
  values ('00000000-0000-0000-0000-000000000000', uid, 'authenticated', 'authenticated', e, crypt(p_password, gen_salt('bf')), now(),
          '{"provider":"email","providers":["email"]}', jsonb_build_object('full_name', p_full_name), now(), now(), '', '', '', '');
  insert into auth.identities (provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
  values (uid::text, uid, jsonb_build_object('sub', uid::text, 'email', e, 'email_verified', true), 'email', now(), now(), now());

  -- trigger on_auth_user_created đã tạo profile; cập nhật đơn vị, chức vụ, vai trò
  update profiles set full_name = coalesce(p_full_name, ''), position = coalesce(p_position, ''), unit_id = p_unit,
                      roles = coalesce(nullif(p_roles, '{}'), '{viewer}')
  where id = uid;
  return uid;
end $$;

create or replace function public.admin_set_password(p_user uuid, p_password text) returns void
language plpgsql security definer set search_path = public, auth, extensions as $$
begin
  if not has_role('admin') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if length(coalesce(p_password, '')) < 8 then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Mật khẩu cần ít nhất 8 ký tự'; end if;
  update auth.users set encrypted_password = crypt(p_password, gen_salt('bf')), updated_at = now() where id = p_user;
  if not found then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Không tìm thấy người dùng'; end if;
end $$;

-- Không cho tự bỏ quyền admin của chính mình (tránh khoá hệ thống)
create or replace function public.guard_self_admin() returns trigger
language plpgsql as $$
begin
  if new.id = auth.uid() and 'admin' = any(old.roles) and (not 'admin' = any(new.roles) or not new.is_active) then
    raise exception 'NOT_ALLOWED' using errcode = '42501', detail = 'Không thể tự bỏ quyền quản trị của chính mình';
  end if;
  return new;
end $$;
drop trigger if exists profiles_guard_self_admin on public.profiles;
create trigger profiles_guard_self_admin before update on public.profiles for each row execute function public.guard_self_admin();

revoke execute on function public.admin_list_users, public.admin_create_user, public.admin_set_password from anon, public;
grant execute on function public.admin_list_users, public.admin_create_user, public.admin_set_password to authenticated;

-- Quản trị được tắt quy trình riêng (quy trình mặc định chỉ thay bằng phiên bản mới qua save_workflow)
drop policy if exists wf_admin_update on public.approval_workflows;
create policy wf_admin_update on public.approval_workflows for update to authenticated
  using (public.has_role('admin')) with check (public.has_role('admin'));

-- ===== supabase/seed.sql =====
-- Dữ liệu khởi tạo: công ty, đơn vị, hạng mục, quy trình duyệt mặc định.
-- User mẫu chỉ dùng cho môi trường local (supabase start); KHÔNG chạy phần user mẫu trên production.

insert into public.companies (code, name, number_suffix, number_aliases) values
  ('TV', 'Tư vấn',     'TV',   '{BĐTV}'),
  ('VD', 'Viễn Đông',  'BĐVĐ', '{VD,BĐVD}'),
  ('MT', 'Miền Trung', 'BĐMT', '{MT}')
on conflict (code) do nothing;

insert into public.units (name, company_id, sees_all_companies)
select 'Công ty ' || c.name, c.id, false from public.companies c
on conflict (name) do nothing;
insert into public.units (name, sees_all_companies) values
  ('BĐH dự án Long Phú 1 / Bộ phận vật tư', true),
  ('Phòng Xây lắp TCT', true),
  ('Phòng Kinh doanh TCT', true),
  ('Ban Tổng giám đốc', true)
on conflict (name) do nothing;

insert into public.work_items (name, aliases) values
  ('Early Work', '{}'),
  ('Gói thầu T8', '{}'),
  ('Power House', '{}'),
  ('Mương cáp, nhà PHB', '{"Nhà PHB mương cáp","Nhà PHB"}'),
  ('Bê tông đúc sẵn', '{"Bê tông đúc sẳn - hệ thống dapbank trong site"}'),
  ('Lắp dựng Woshop trong site', '{}'),
  ('Tài sản, công cụ dụng cụ', '{}'),
  ('Pipe Racks', '{}'),
  ('Chưa phân loại', '{}')
on conflict (name) do nothing;

-- Quy trình mặc định theo khối chữ ký trên mẫu phiếu BDCC
with wf as (
  insert into public.approval_workflows (company_id, form_type, name, version)
  select null, null, 'Quy trình mặc định', 1
  where not exists (select 1 from public.approval_workflows where is_active and company_id is null and form_type is null)
  returning id
)
insert into public.approval_steps (workflow_id, step_order, name, assignee_unit_id, assignee_same_company, can_edit_approved_qty, comment_only, signature_key)
select wf.id, s.ord, s.name, u.id, s.same, s.edit, s.comment, s.sig
from wf cross join (values
  (1, 'Chỉ huy trưởng đơn vị',          null,                                          true,  true,  false, 'chi_huy_truong'),
  (2, 'BĐH dự án / Bộ phận vật tư',      'BĐH dự án Long Phú 1 / Bộ phận vật tư',       false, true,  false, 'bdh_vat_tu'),
  (3, 'Ý kiến Phòng Xây lắp TCT',        'Phòng Xây lắp TCT',                           false, false, true,  'xay_lap'),
  (4, 'Phòng Kinh doanh TCT',            'Phòng Kinh doanh TCT',                        false, false, false, 'kinh_doanh'),
  (5, 'Phó Tổng giám đốc phụ trách',     'Ban Tổng giám đốc',                           false, false, false, 'ptgd')
) as s(ord, name, unit_name, same, edit, comment, sig)
left join public.units u on u.name = s.unit_name;
