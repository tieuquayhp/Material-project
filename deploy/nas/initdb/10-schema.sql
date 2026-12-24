-- SINH TỰ ĐỘNG bởi deploy/nas/build-schema.sh — không sửa tay.
\set ON_ERROR_STOP on

-- ===== supabase/bootstrap.sql =====
-- Khởi tạo Postgres thường (không phải Supabase) cho Material-project — spec 003.
-- Tạo các role, schema `auth`, `storage`, `extensions` mà migrations dựa vào. Chạy MỘT lần trước migrations,
-- chạy lại vẫn an toàn. Mật khẩu role `authenticator` đặt riêng khi khởi tạo trên NAS (không nằm trong repo).

do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin noinherit; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin noinherit; end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role nologin noinherit bypassrls; end if;
  -- PostgREST đăng nhập bằng role này rồi chuyển sang anon/authenticated theo JWT
  if not exists (select 1 from pg_roles where rolname = 'authenticator') then create role authenticator login noinherit; end if;
end $$;
do $$ begin
  if not pg_has_role('authenticator', 'anon', 'member') then grant anon, authenticated, service_role to authenticator; end if;
end $$;

-- Supabase cài pgcrypto vào schema extensions; migrations gọi extensions.crypt/gen_salt
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
grant usage on schema extensions to anon, authenticated, service_role;

-- ===== Tài khoản đăng nhập (giữ cấu trúc tương thích auth.users của Supabase) =====
create schema if not exists auth;
create table if not exists auth.users (
  instance_id uuid,
  id uuid primary key default gen_random_uuid(),
  aud text, role text,
  email text unique,
  encrypted_password text,
  email_confirmed_at timestamptz,
  last_sign_in_at timestamptz,
  raw_app_meta_data jsonb default '{}',
  raw_user_meta_data jsonb default '{}',
  created_at timestamptz default now(), updated_at timestamptz default now(),
  confirmation_token text, email_change text, email_change_token_new text, recovery_token text,
  banned_until timestamptz
);
create table if not exists auth.identities (
  id uuid primary key default gen_random_uuid(),
  provider_id text not null,
  user_id uuid not null references auth.users(id) on delete cascade,
  identity_data jsonb not null,
  provider text not null,
  last_sign_in_at timestamptz, created_at timestamptz, updated_at timestamptz,
  unique (provider_id, provider)
);

-- auth.uid(): PostgREST (v10+) đặt request.jwt.claims (JSON); test cũ đặt request.jwt.claim.sub
create or replace function auth.uid() returns uuid language sql stable as $$
  select coalesce(
    nullif(current_setting('request.jwt.claim.sub', true), ''),
    nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub'
  )::uuid
$$;
create or replace function auth.role() returns text language sql stable as $$
  select coalesce(
    nullif(current_setting('request.jwt.claim.role', true), ''),
    nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role'
  )
$$;
grant usage on schema auth to anon, authenticated, service_role;
grant execute on function auth.uid(), auth.role() to anon, authenticated, service_role;

-- ===== Lưu file: chỉ siêu dữ liệu + RLS; nội dung file nằm trên đĩa NAS =====
create schema if not exists storage;
create table if not exists storage.buckets (
  id text primary key, name text, public boolean default false, file_size_limit bigint,
  allowed_mime_types text[], created_at timestamptz default now()
);
create table if not exists storage.objects (
  id uuid primary key default gen_random_uuid(),
  bucket_id text references storage.buckets(id),
  name text,
  owner uuid default auth.uid(),
  metadata jsonb default '{}',
  created_at timestamptz default now(),
  unique (bucket_id, name)
);
alter table storage.objects enable row level security;
create or replace function storage.foldername(name text) returns text[] language sql immutable as $$
  select (string_to_array(name, '/'))[1:array_length(string_to_array(name, '/'), 1) - 1]
$$;
grant usage on schema storage to authenticated, service_role;
grant select, insert on storage.objects to authenticated;
grant select on storage.buckets to authenticated;
grant all on storage.objects, storage.buckets to service_role;

-- quyền mặc định giống Supabase: bảng/hàm mới trong public cấp cho các role API (RLS vẫn áp dụng)
grant usage on schema public to anon, authenticated, service_role;
alter default privileges in schema public grant select, insert, update, delete on tables to authenticated, service_role;
alter default privileges in schema public grant usage, select on sequences to authenticated, service_role;
alter default privileges in schema public grant execute on functions to authenticated, service_role;
-- hàm mới không tự cấp cho PUBLIC (anon chỉ được gọi các hàm được cấp riêng, như app_login)
alter default privileges in schema public revoke execute on functions from public;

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

-- ===== supabase/migrations/20261128000010_attachments.sql =====
-- Hồ sơ đính kèm 5 ngăn (FR-010, FR-011, US4). File lưu ở Storage bucket "attachments", đường dẫn {request_id}/{uuid}-{tên file}.
-- File cũ từ Lark chỉ lưu mã file (lark_token) để mở bằng phiên Lark của người xem.

do $$ begin
  create type public.attachment_slot as enum ('pdn', 'delivery_note', 'supplier_payment_request', 'payment_file', 'debit_file');
exception when duplicate_object then null; end $$;

create table if not exists public.attachments (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.requests(id) on delete cascade,
  slot public.attachment_slot not null default 'pdn',
  file_name text not null,
  mime text not null default '',
  size bigint not null default 0,
  storage_path text unique,
  lark_token text,
  source text not null default 'app' check (source in ('app', 'lark')),
  legacy_key text unique, -- chống nhập trùng file cũ: 'lark:<token>' hoặc 'web:<id>'
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  removed_at timestamptz,
  removed_by uuid,
  check (storage_path is not null or lark_token is not null)
);
create index if not exists attachments_request on public.attachments (request_id, slot) where removed_at is null;

drop trigger if exists attachments_audit on public.attachments;
create trigger attachments_audit after insert or update or delete on public.attachments
  for each row execute function public.audit_row();

alter table public.attachments enable row level security;

-- Xem: ai xem được phiếu thì xem được file
drop policy if exists attachments_select on public.attachments;
create policy attachments_select on public.attachments for select to authenticated
  using (exists (select 1 from public.requests r where r.id = request_id));

-- Thêm: người lập của công ty phiếu, hoặc quản trị; ở mọi trạng thái (phiếu giao hàng, hồ sơ TT đến sau khi duyệt)
drop policy if exists attachments_insert on public.attachments;
create policy attachments_insert on public.attachments for insert to authenticated
  with check (source = 'app' and removed_at is null
              and exists (select 1 from public.requests r where r.id = request_id and public.can_write_company(r.company_id)));

-- Không xoá hẳn: chỉ đánh dấu huỷ (removed_at); không có policy delete
drop policy if exists attachments_update on public.attachments;
create policy attachments_update on public.attachments for update to authenticated
  using (removed_at is null and exists (select 1 from public.requests r where r.id = request_id and public.can_write_company(r.company_id)))
  with check (removed_at is not null and removed_by = auth.uid());

-- Chỉ cho đổi removed_at/removed_by khi cập nhật
create or replace function public.guard_attachment_update() returns trigger
language plpgsql set search_path = public as $$
begin
  if (new.request_id, new.slot, new.file_name, new.storage_path, new.lark_token, new.source, new.created_by)
     is distinct from (old.request_id, old.slot, old.file_name, old.storage_path, old.lark_token, old.source, old.created_by) then
    raise exception 'NOT_ALLOWED' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists attachments_guard on public.attachments;
create trigger attachments_guard before update on public.attachments
  for each row execute function public.guard_attachment_update();

-- Storage: bucket riêng tư, tối đa 20 MB/file
insert into storage.buckets (id, name, public, file_size_limit)
values ('attachments', 'attachments', false, 20971520)
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit;

drop policy if exists attachments_obj_select on storage.objects;
create policy attachments_obj_select on storage.objects for select to authenticated
  using (bucket_id = 'attachments'
         and exists (select 1 from public.requests r where r.id::text = (storage.foldername(name))[1]));

drop policy if exists attachments_obj_insert on storage.objects;
create policy attachments_obj_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'attachments'
              and exists (select 1 from public.requests r where r.id::text = (storage.foldername(name))[1]
                          and public.can_write_company(r.company_id)));

-- Số file phiếu đề nghị còn hiệu lực của mỗi phiếu (lọc "có/chưa có file PĐN", FR-012/013)
create or replace view public.request_pdn_files with (security_invoker = true) as
  select request_id, count(*)::int as n from public.attachments
  where slot = 'pdn' and removed_at is null group by request_id;
grant select on public.request_pdn_files to authenticated;

-- ===== supabase/migrations/20261128000011_supplier_materials.sql =====
-- Danh mục vật tư theo nhà cung cấp: một vật tư có thể do nhiều NCC cấp, mỗi NCC có giá và ghi chú riêng.

alter table public.materials add column if not exists aliases text[] not null default '{}';
alter table public.materials add column if not exists note text;
-- tên vật tư không trùng (không phân biệt hoa thường, khoảng trắng thừa) để nhập lại không bị nhân đôi
create unique index if not exists materials_name_key
  on public.materials (lower(regexp_replace(btrim(name), '\s+', ' ', 'g')));

create table if not exists public.supplier_materials (
  id uuid primary key default gen_random_uuid(),
  supplier_id uuid not null references public.suppliers(id) on delete cascade,
  material_id uuid not null references public.materials(id) on delete cascade,
  unit_price numeric check (unit_price is null or unit_price >= 0), -- đơn giá chưa VAT
  vat_rate numeric check (vat_rate is null or (vat_rate >= 0 and vat_rate < 100)), -- phần trăm
  note text,
  created_at timestamptz not null default now(),
  unique (supplier_id, material_id)
);
create index if not exists supplier_materials_material on public.supplier_materials (material_id);

alter table public.supplier_materials enable row level security;
drop policy if exists supplier_materials_read on public.supplier_materials;
create policy supplier_materials_read on public.supplier_materials for select to authenticated using (true);
drop policy if exists supplier_materials_admin on public.supplier_materials;
create policy supplier_materials_admin on public.supplier_materials for all to authenticated
  using (public.has_role('admin')) with check (public.has_role('admin'));

-- ===== supabase/migrations/20261128000012_purchase_orders.sql =====
-- Đơn đặt hàng (US5, FR-016, FR-017, FR-008). Mỗi đơn cho một NCC, có thể gắn một phiếu đề nghị.
-- Chỉ thêm/sửa qua hàm RPC để lưu đầu đơn và dòng trong một transaction và cập nhật trạng thái phiếu.

do $$ begin
  create type public.po_status as enum ('open', 'received', 'cancelled');
exception when duplicate_object then null; end $$;

create table if not exists public.purchase_orders (
  id uuid primary key default gen_random_uuid(),
  po_no text not null unique,
  po_seq int,
  order_date date not null default current_date,
  expected_date date,
  company_id uuid not null references public.companies(id),
  request_id uuid references public.requests(id),
  supplier_id uuid not null references public.suppliers(id),
  note text not null default '',
  status public.po_status not null default 'open',
  -- thông tin in đơn (đợt, số HĐNT, nơi giao, người nhận…), lưu lại để lần sau tự điền
  print_info jsonb not null default '{}',
  legacy_key text unique,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid() references public.profiles(id),
  cancelled_at timestamptz,
  cancelled_by uuid references public.profiles(id)
);
create index if not exists purchase_orders_request on public.purchase_orders (request_id);
create index if not exists purchase_orders_supplier on public.purchase_orders (supplier_id);

create table if not exists public.purchase_order_lines (
  id uuid primary key default gen_random_uuid(),
  po_id uuid not null references public.purchase_orders(id) on delete cascade,
  line_no int not null,
  request_line_id uuid references public.request_lines(id),
  material_id uuid references public.materials(id),
  name text not null,
  unit text not null default '',
  qty_ordered numeric not null check (qty_ordered > 0),
  qty_received numeric not null default 0 check (qty_received >= 0),
  unit_price numeric check (unit_price is null or unit_price >= 0),
  note text not null default '',
  unique (po_id, line_no)
);
create index if not exists po_lines_request_line on public.purchase_order_lines (request_line_id);

drop trigger if exists purchase_orders_audit on public.purchase_orders;
create trigger purchase_orders_audit after insert or update or delete on public.purchase_orders
  for each row execute function public.audit_row();

-- Đọc: người xem mọi công ty, hoặc đơn thuộc công ty mình. Ghi: chỉ qua hàm RPC bên dưới.
alter table public.purchase_orders enable row level security;
alter table public.purchase_order_lines enable row level security;
drop policy if exists po_read on public.purchase_orders;
create policy po_read on public.purchase_orders for select to authenticated
  using (public.auth_sees_all() or company_id = public.auth_company());
drop policy if exists po_lines_read on public.purchase_order_lines;
create policy po_lines_read on public.purchase_order_lines for select to authenticated
  using (exists (select 1 from public.purchase_orders o where o.id = po_id));

-- Số lượng đã đặt / đã nhận theo dòng phiếu (đơn chưa huỷ)
create or replace view public.request_line_progress with (security_invoker = true) as
select l.id as request_line_id, l.request_id,
  coalesce(sum(pl.qty_ordered) filter (where o.status <> 'cancelled'), 0) as qty_ordered,
  coalesce(sum(pl.qty_received) filter (where o.status <> 'cancelled'), 0) as qty_received
from public.request_lines l
left join public.purchase_order_lines pl on pl.request_line_id = l.id
left join public.purchase_orders o on o.id = pl.po_id
group by l.id, l.request_id;

-- Cập nhật trạng thái phiếu theo đơn (FR-008): approved → ordered → delivered. Không tự hạ Đã giao đủ.
create or replace function public.refresh_request_order_status(p_request uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r requests; has_po boolean; all_received boolean;
begin
  if p_request is null then return; end if;
  select * into r from requests where id = p_request for update;
  if not found or r.status not in ('approved', 'ordered') then return; end if;
  select exists (select 1 from purchase_orders where request_id = p_request and status <> 'cancelled') into has_po;
  -- đủ hàng khi mọi dòng có số duyệt (hoặc đề nghị) đều đã nhận đủ
  select bool_and(coalesce(p.qty_received, 0) >= coalesce(l.qty_approved, l.qty_requested, 0))
    into all_received
  from request_lines l left join request_line_progress p on p.request_line_id = l.id
  where l.request_id = p_request and coalesce(l.qty_approved, l.qty_requested, 0) > 0;
  update requests set status = case
      when has_po and coalesce(all_received, false) then 'delivered'
      when has_po then 'ordered'
      else 'approved' end::request_status
  where id = p_request;
end $$;

-- Lưu đơn (thêm mới khi p->>'id' rỗng). p: {id, po_no, order_date, expected_date, request_id, company_id,
-- supplier_id, note, over_confirmed, lines:[{request_line_id, material_id, name, unit, qty_ordered, note}]}
create or replace function public.save_purchase_order(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := nullif(p->>'id', '')::uuid;
  v_req requests;
  v_company uuid;
  v_old purchase_orders;
  v_no text := nullif(btrim(p->>'po_no'), '');
  v_seq int;
  l jsonb;
  i int := 0;
begin
  if nullif(p->>'request_id', '') is not null then
    select * into v_req from requests where id = (p->>'request_id')::uuid;
    if not found then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
    if v_req.status not in ('approved', 'ordered', 'delivered') then
      raise exception 'PO_REQUEST_NOT_APPROVED' using errcode = 'P0001';
    end if;
    v_company := v_req.company_id;
  else
    v_company := nullif(p->>'company_id', '')::uuid;
  end if;
  if v_company is null or not can_write_company(v_company) then
    raise exception 'NOT_ALLOWED' using errcode = '42501';
  end if;
  if nullif(p->>'supplier_id', '') is null then raise exception 'VALIDATION' using errcode = 'P0001'; end if;
  if jsonb_array_length(coalesce(p->'lines', '[]')) = 0 then raise exception 'VALIDATION' using errcode = 'P0001'; end if;

  if v_id is not null then
    select * into v_old from purchase_orders where id = v_id for update;
    if not found or not can_write_company(v_old.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
    if v_old.status = 'cancelled' then raise exception 'PO_CANCELLED' using errcode = 'P0001'; end if;
  end if;

  -- số đơn tự tăng ĐH-0001 khi để trống
  perform pg_advisory_xact_lock(hashtext('purchase_orders_no'));
  if v_no is null then
    if v_old.id is not null then v_no := v_old.po_no; v_seq := v_old.po_seq;
    else
      select coalesce(max(po_seq), 0) + 1 into v_seq from purchase_orders;
      v_no := 'ĐH-' || lpad(v_seq::text, 4, '0');
    end if;
  else
    v_seq := nullif(substring(v_no from '^ĐH-(\d+)$'), '')::int;
  end if;
  if exists (select 1 from purchase_orders where po_no = v_no and id is distinct from v_id) then
    raise exception 'PO_DUPLICATE_NO' using errcode = 'P0001';
  end if;

  if v_id is null then
    insert into purchase_orders (po_no, po_seq, order_date, expected_date, company_id, request_id, supplier_id, note)
    values (v_no, v_seq, coalesce(nullif(p->>'order_date', '')::date, current_date), nullif(p->>'expected_date', '')::date,
      v_company, v_req.id, (p->>'supplier_id')::uuid, coalesce(p->>'note', ''))
    returning id into v_id;
  else
    update purchase_orders set po_no = v_no, po_seq = v_seq,
      order_date = coalesce(nullif(p->>'order_date', '')::date, order_date),
      expected_date = nullif(p->>'expected_date', '')::date,
      supplier_id = (p->>'supplier_id')::uuid, note = coalesce(p->>'note', '')
    where id = v_id;
  end if;

  -- giữ số đã nhận của dòng cũ theo dòng phiếu / tên vật tư
  create temp table if not exists _po_old_recv (request_line_id uuid, name text, qty numeric) on commit drop;
  delete from _po_old_recv;
  insert into _po_old_recv select request_line_id, lower(name), qty_received from purchase_order_lines where po_id = v_id;
  delete from purchase_order_lines where po_id = v_id;
  for l in select * from jsonb_array_elements(p->'lines') loop
    i := i + 1;
    if nullif(btrim(l->>'name'), '') is null or coalesce((l->>'qty_ordered')::numeric, 0) <= 0 then
      raise exception 'VALIDATION' using errcode = 'P0001';
    end if;
    if nullif(l->>'request_line_id', '') is not null and not exists (
      select 1 from request_lines where id = (l->>'request_line_id')::uuid and request_id = v_req.id) then
      raise exception 'VALIDATION' using errcode = 'P0001';
    end if;
    insert into purchase_order_lines (po_id, line_no, request_line_id, material_id, name, unit, qty_ordered, qty_received, unit_price, note)
    values (v_id, i, nullif(l->>'request_line_id', '')::uuid, nullif(l->>'material_id', '')::uuid, btrim(l->>'name'),
      coalesce(l->>'unit', ''), (l->>'qty_ordered')::numeric,
      coalesce((select o.qty from _po_old_recv o where o.request_line_id is not distinct from nullif(l->>'request_line_id', '')::uuid
        and o.name = lower(btrim(l->>'name')) limit 1), 0),
      nullif(l->>'unit_price', '')::numeric, coalesce(l->>'note', ''));
  end loop;

  -- đặt vượt số duyệt phải được xác nhận (FR-017)
  if not coalesce((p->>'over_confirmed')::boolean, false) and exists (
    select 1 from request_line_progress pr join request_lines rl on rl.id = pr.request_line_id
    where rl.request_id = v_req.id and pr.qty_ordered > coalesce(rl.qty_approved, rl.qty_requested, 0)
      and coalesce(rl.qty_approved, rl.qty_requested) is not null) then
    raise exception 'PO_OVER_ORDERED' using errcode = 'P0001';
  end if;

  perform refresh_request_order_status(v_req.id);
  if v_old.request_id is distinct from v_req.id then perform refresh_request_order_status(v_old.request_id); end if;
  return v_id;
end $$;

-- Ghi số đã nhận theo dòng (nhập tay ở v1, sau này lấy từ nhập kho). p_lines: [{id, qty_received}]
create or replace function public.receive_purchase_order(p_id uuid, p_lines jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare o purchase_orders; l jsonb;
begin
  select * into o from purchase_orders where id = p_id for update;
  if not found or not can_write_company(o.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if o.status = 'cancelled' then raise exception 'PO_CANCELLED' using errcode = 'P0001'; end if;
  for l in select * from jsonb_array_elements(p_lines) loop
    if coalesce((l->>'qty_received')::numeric, 0) < 0 then raise exception 'VALIDATION' using errcode = 'P0001'; end if;
    update purchase_order_lines set qty_received = coalesce((l->>'qty_received')::numeric, 0)
    where id = (l->>'id')::uuid and po_id = p_id;
  end loop;
  update purchase_orders set status = case
      when not exists (select 1 from purchase_order_lines where po_id = p_id and qty_received < qty_ordered) then 'received'
      else 'open' end::po_status
  where id = p_id;
  perform refresh_request_order_status(o.request_id);
end $$;

create or replace function public.cancel_purchase_order(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare o purchase_orders;
begin
  select * into o from purchase_orders where id = p_id for update;
  if not found or not can_write_company(o.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  update purchase_orders set status = 'cancelled', cancelled_at = now(), cancelled_by = auth.uid() where id = p_id;
  perform refresh_request_order_status(o.request_id);
end $$;

-- Lưu thông tin in đơn để lần sau tự điền (số HĐNT dùng lại cho các đơn sau của cùng NCC)
create or replace function public.save_po_print_info(p_id uuid, p_info jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare o purchase_orders;
begin
  select * into o from purchase_orders where id = p_id;
  if not found or not can_write_company(o.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  update purchase_orders set print_info = coalesce(p_info, '{}') where id = p_id;
end $$;

revoke all on function public.refresh_request_order_status(uuid) from public;
grant execute on function public.save_purchase_order(jsonb), public.receive_purchase_order(uuid, jsonb),
  public.cancel_purchase_order(uuid), public.save_po_print_info(uuid, jsonb) to authenticated;

-- ===== supabase/migrations/20261128000013_gate_passes.sql =====
-- Thủ tục > Giấy vào cổng theo mẫu LP1PP: Giấy phép mang vật tư thiết bị vào dự án (luôn có),
-- kèm Visitor request + Visitor site safety induction cho lái xe của xe cẩu (chỉ khi có xe cẩu giao hàng).
-- Luồng: Nháp → Đã nộp CĐT → CĐT đồng ý / CĐT không đồng ý (người lập ghi lại kết quả); huỷ được ở mọi bước.
-- Ghi chỉ qua hàm RPC để lưu đầu giấy, vật tư và xe trong một transaction.

-- Bản nháp đầu (cùng ngày) có cấu trúc khác: bỏ đi nếu chưa có giấy nào
do $$
declare n int;
begin
  if to_regclass('public.gate_pass_people') is not null then
    execute 'select count(*) from public.gate_passes' into n;
    if n = 0 then
      drop table public.gate_pass_people;
      drop table if exists public.gate_pass_vehicles;
      drop table public.gate_passes;
    end if;
  end if;
end $$;

do $$ begin
  create type public.gate_pass_status as enum ('draft', 'submitted', 'approved', 'rejected', 'cancelled');
exception when duplicate_object then null; end $$;

create table if not exists public.gate_passes (
  id uuid primary key default gen_random_uuid(),
  -- số theo hướng dẫn LP1PP: [####].[MAT].[CTR code].[LP1PP].[yyyymmdd]
  pass_no text not null unique,
  pass_seq int,
  ctr_code text not null default 'BDCC',
  company_id uuid not null references public.companies(id), -- công ty nhận hàng ("Cấp BĐVĐ")
  supplier_id uuid references public.suppliers(id),
  request_date date not null default current_date,
  -- 1. Thông tin nhà thầu
  contractor_name text not null default 'PTSC/BDCC',
  package_name text not null default 'Gói thầu T08',
  requester_name text not null default '',
  requester_position text not null default '',
  requester_phone text not null default '',
  transport_means text not null default '',
  -- 2. Thời gian mang vào, cổng
  bring_in_from date not null default current_date,
  bring_in_to date not null default current_date,
  bring_in_time text not null default '07h30',
  gate text not null default 'A2',
  -- Visitor request (chỉ in khi có xe cẩu): người yêu cầu bên HSE
  visit_purpose text not null default 'Vận hành cẩu tự hành giao hàng',
  visitor_requester_name text not null default '',
  visitor_requester_position text not null default '',
  visitor_requester_company text not null default 'BDCC',
  visitor_requester_phone text not null default '',
  note text not null default '',
  status public.gate_pass_status not null default 'draft',
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid() references public.profiles(id),
  submitted_at timestamptz,
  decided_at timestamptz,
  decided_by uuid references public.profiles(id),
  decision_note text not null default '',
  constraint gate_pass_dates check (bring_in_to >= bring_in_from)
);
create index if not exists gate_passes_company on public.gate_passes (company_id);
create index if not exists gate_passes_dates on public.gate_passes (bring_in_from, bring_in_to);

-- Xe và lái xe. is_crane = xe cẩu tự hành: lái xe phải có Visitor request + Safety induction
create table if not exists public.gate_pass_vehicles (
  id uuid primary key default gen_random_uuid(),
  pass_id uuid not null references public.gate_passes(id) on delete cascade,
  line_no int not null,
  plate_no text not null,
  vehicle_type text not null default '',
  is_crane boolean not null default false,
  driver_name text not null default '',
  driver_id_number text not null default '', -- CCCD
  driver_address text not null default '',
  driver_phone text not null default '',
  driver_company text not null default '',
  unique (pass_id, line_no)
);

-- Vật tư thiết bị mang vào
create table if not exists public.gate_pass_items (
  id uuid primary key default gen_random_uuid(),
  pass_id uuid not null references public.gate_passes(id) on delete cascade,
  line_no int not null,
  name text not null,
  register_no text not null default '',
  item_type text not null default '',
  unit text not null default '',
  qty numeric check (qty is null or qty >= 0),
  remark text not null default '', -- VD "Cấp BĐVĐ xe 67C-122.98"
  unique (pass_id, line_no)
);

drop trigger if exists gate_passes_audit on public.gate_passes;
create trigger gate_passes_audit after insert or update or delete on public.gate_passes
  for each row execute function public.audit_row();

-- Đọc: người xem mọi công ty, hoặc giấy thuộc công ty mình. Ghi: chỉ qua hàm RPC bên dưới.
alter table public.gate_passes enable row level security;
alter table public.gate_pass_vehicles enable row level security;
alter table public.gate_pass_items enable row level security;
drop policy if exists gate_passes_read on public.gate_passes;
create policy gate_passes_read on public.gate_passes for select to authenticated
  using (public.auth_sees_all() or company_id = public.auth_company());
drop policy if exists gate_pass_vehicles_read on public.gate_pass_vehicles;
create policy gate_pass_vehicles_read on public.gate_pass_vehicles for select to authenticated
  using (exists (select 1 from public.gate_passes g where g.id = pass_id));
drop policy if exists gate_pass_items_read on public.gate_pass_items;
create policy gate_pass_items_read on public.gate_pass_items for select to authenticated
  using (exists (select 1 from public.gate_passes g where g.id = pass_id));

drop function if exists public.decide_gate_pass(uuid, boolean, text);

-- Lưu giấy (thêm mới khi p->>'id' rỗng). Khoá JSON trùng tên cột; thêm items:[{name, register_no, item_type, unit,
-- qty, remark}], vehicles:[{plate_no, vehicle_type, is_crane, driver_name, driver_id_number, driver_address,
-- driver_phone, driver_company}]. Sửa giấy CĐT không đồng ý thì giấy quay về Nháp.
create or replace function public.save_gate_pass(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := nullif(p->>'id', '')::uuid;
  v_company uuid := nullif(p->>'company_id', '')::uuid;
  v_old gate_passes;
  v_no text := nullif(btrim(p->>'pass_no'), '');
  v_ctr text := coalesce(nullif(btrim(p->>'ctr_code'), ''), 'BDCC');
  v_seq int;
  v_from date := coalesce(nullif(p->>'bring_in_from', '')::date, current_date);
  v_to date := coalesce(nullif(p->>'bring_in_to', '')::date, nullif(p->>'bring_in_from', '')::date, current_date);
  v_req date := coalesce(nullif(p->>'request_date', '')::date, current_date);
  l jsonb;
  i int;
begin
  if v_id is not null then
    select * into v_old from gate_passes where id = v_id for update;
    if not found or not can_write_company(v_old.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
    if v_old.status not in ('draft', 'rejected') then raise exception 'GP_NOT_EDITABLE' using errcode = 'P0001'; end if;
    v_company := coalesce(v_company, v_old.company_id);
  end if;
  if v_company is null or not can_write_company(v_company) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if v_to < v_from then raise exception 'GP_BAD_DATES' using errcode = 'P0001'; end if;
  if jsonb_array_length(coalesce(p->'items', '[]')) = 0 then raise exception 'GP_EMPTY' using errcode = 'P0001'; end if;

  -- số giấy tự tăng theo mẫu 0001.MAT.BDCC.LP1PP.yyyymmdd (ngày mang vào) khi để trống
  perform pg_advisory_xact_lock(hashtext('gate_passes_no'));
  if v_no is null then
    v_seq := v_old.pass_seq;
    if v_seq is null then select coalesce(max(pass_seq), 0) + 1 into v_seq from gate_passes; end if;
    v_no := lpad(v_seq::text, 4, '0') || '.MAT.' || v_ctr || '.LP1PP.' || to_char(v_from, 'YYYYMMDD');
  else
    v_seq := coalesce(nullif(substring(v_no from '^(\d+)\.MAT\.'), '')::int, v_old.pass_seq);
  end if;
  if exists (select 1 from gate_passes where pass_no = v_no and id is distinct from v_id) then
    raise exception 'GP_DUPLICATE_NO' using errcode = 'P0001';
  end if;

  if v_id is null then
    insert into gate_passes (pass_no, pass_seq, company_id) values (v_no, v_seq, v_company) returning id into v_id;
  end if;
  update gate_passes set
    pass_no = v_no, pass_seq = v_seq, ctr_code = v_ctr, company_id = v_company,
    supplier_id = nullif(p->>'supplier_id', '')::uuid,
    request_date = v_req,
    contractor_name = coalesce(btrim(p->>'contractor_name'), ''),
    package_name = coalesce(btrim(p->>'package_name'), ''),
    requester_name = coalesce(btrim(p->>'requester_name'), ''),
    requester_position = coalesce(btrim(p->>'requester_position'), ''),
    requester_phone = coalesce(btrim(p->>'requester_phone'), ''),
    transport_means = coalesce(btrim(p->>'transport_means'), ''),
    bring_in_from = v_from, bring_in_to = v_to,
    bring_in_time = coalesce(btrim(p->>'bring_in_time'), ''),
    gate = coalesce(btrim(p->>'gate'), ''),
    visit_purpose = coalesce(btrim(p->>'visit_purpose'), ''),
    visitor_requester_name = coalesce(btrim(p->>'visitor_requester_name'), ''),
    visitor_requester_position = coalesce(btrim(p->>'visitor_requester_position'), ''),
    visitor_requester_company = coalesce(btrim(p->>'visitor_requester_company'), ''),
    visitor_requester_phone = coalesce(btrim(p->>'visitor_requester_phone'), ''),
    note = coalesce(btrim(p->>'note'), ''),
    status = 'draft', decided_at = null, decided_by = null
  where id = v_id;

  -- danh sách vật tư và xe được ghi lại toàn bộ mỗi lần lưu
  delete from gate_pass_items where pass_id = v_id;
  delete from gate_pass_vehicles where pass_id = v_id;
  i := 0;
  for l in select * from jsonb_array_elements(coalesce(p->'items', '[]')) loop
    if nullif(btrim(l->>'name'), '') is null then raise exception 'VALIDATION' using errcode = 'P0001'; end if;
    i := i + 1;
    insert into gate_pass_items (pass_id, line_no, name, register_no, item_type, unit, qty, remark)
    values (v_id, i, btrim(l->>'name'), coalesce(btrim(l->>'register_no'), ''), coalesce(btrim(l->>'item_type'), ''),
            coalesce(btrim(l->>'unit'), ''), nullif(l->>'qty', '')::numeric, coalesce(btrim(l->>'remark'), ''));
  end loop;
  i := 0;
  for l in select * from jsonb_array_elements(coalesce(p->'vehicles', '[]')) loop
    if nullif(btrim(l->>'plate_no'), '') is null then raise exception 'VALIDATION' using errcode = 'P0001'; end if;
    i := i + 1;
    insert into gate_pass_vehicles (pass_id, line_no, plate_no, vehicle_type, is_crane, driver_name, driver_id_number,
                                    driver_address, driver_phone, driver_company)
    values (v_id, i, upper(regexp_replace(btrim(l->>'plate_no'), '\s+', ' ', 'g')), coalesce(btrim(l->>'vehicle_type'), ''),
            coalesce((l->>'is_crane')::boolean, false), coalesce(btrim(l->>'driver_name'), ''),
            coalesce(btrim(l->>'driver_id_number'), ''), coalesce(btrim(l->>'driver_address'), ''),
            coalesce(btrim(l->>'driver_phone'), ''), coalesce(btrim(l->>'driver_company'), ''));
  end loop;
  return v_id;
end $$;

-- Đánh dấu đã nộp CĐT: Nháp → Đã nộp CĐT
create or replace function public.submit_gate_pass(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare g gate_passes;
begin
  select * into g from gate_passes where id = p_id for update;
  if not found or not can_write_company(g.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if g.status <> 'draft' then raise exception 'GP_BAD_STATUS' using errcode = 'P0001'; end if;
  update gate_passes set status = 'submitted', submitted_at = now() where id = p_id;
end $$;

-- Ghi kết quả CĐT: đồng ý / không đồng ý (kèm lý do). Người lập cùng công ty hoặc quản trị ghi.
create or replace function public.record_gate_pass_result(p_id uuid, p_approved boolean, p_note text default '') returns void
language plpgsql security definer set search_path = public as $$
declare g gate_passes;
begin
  select * into g from gate_passes where id = p_id for update;
  if not found or not can_write_company(g.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if g.status <> 'submitted' then raise exception 'GP_BAD_STATUS' using errcode = 'P0001'; end if;
  if not p_approved and nullif(btrim(p_note), '') is null then raise exception 'VALIDATION' using errcode = 'P0001'; end if;
  update gate_passes set
    status = case when p_approved then 'approved' else 'rejected' end::gate_pass_status,
    decided_at = now(), decided_by = auth.uid(), decision_note = coalesce(btrim(p_note), '')
  where id = p_id;
end $$;

-- Huỷ: người lập của công ty hoặc quản trị, ở mọi bước trừ đã huỷ
create or replace function public.cancel_gate_pass(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare g gate_passes;
begin
  select * into g from gate_passes where id = p_id for update;
  if not found or not can_write_company(g.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if g.status = 'cancelled' then raise exception 'GP_BAD_STATUS' using errcode = 'P0001'; end if;
  update gate_passes set status = 'cancelled' where id = p_id;
end $$;

grant execute on function public.save_gate_pass(jsonb) to authenticated;
grant execute on function public.submit_gate_pass(uuid) to authenticated;
grant execute on function public.record_gate_pass_result(uuid, boolean, text) to authenticated;
grant execute on function public.cancel_gate_pass(uuid) to authenticated;

-- ===== supabase/migrations/20261128000014_catalog_crud.sql =====
-- Quản lý vật tư: thêm thông tin liên hệ cho nhà cung cấp, cho xoá đơn đặt hàng chưa nhận hàng.
-- Danh mục vật tư / NCC vẫn chỉ quản trị được sửa (policy *_admin có sẵn).

alter table public.suppliers add column if not exists address text not null default '';
alter table public.suppliers add column if not exists phone text not null default '';
alter table public.suppliers add column if not exists email text not null default '';
alter table public.suppliers add column if not exists contact_name text not null default '';
-- số hợp đồng nguyên tắc, tự điền khi in đơn đặt hàng
alter table public.suppliers add column if not exists contract_no text not null default '';
alter table public.suppliers add column if not exists bank_account text not null default '';
alter table public.suppliers add column if not exists note text not null default '';

-- Xoá hẳn đơn: chỉ khi chưa nhận hàng (đơn đã nhận thì huỷ để còn lưu vết)
create or replace function public.delete_purchase_order(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare o purchase_orders;
begin
  select * into o from purchase_orders where id = p_id for update;
  if not found or not can_write_company(o.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if o.status <> 'cancelled' and exists (select 1 from purchase_order_lines where po_id = p_id and qty_received > 0) then
    raise exception 'PO_HAS_RECEIPTS' using errcode = 'P0001';
  end if;
  delete from purchase_orders where id = p_id;
  perform refresh_request_order_status(o.request_id);
end $$;

-- Mở lại đơn đã huỷ
create or replace function public.reopen_purchase_order(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare o purchase_orders;
begin
  select * into o from purchase_orders where id = p_id for update;
  if not found or not can_write_company(o.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if o.status <> 'cancelled' then return; end if;
  update purchase_orders set cancelled_at = null, cancelled_by = null, status = case
      when not exists (select 1 from purchase_order_lines where po_id = p_id and qty_received < qty_ordered) then 'received'
      else 'open' end::po_status
  where id = p_id;
  perform refresh_request_order_status(o.request_id);
end $$;

grant execute on function public.delete_purchase_order(uuid), public.reopen_purchase_order(uuid) to authenticated;

-- ===== supabase/migrations/20261128000015_gate_pass_item_receiver.sql =====
-- Giấy vào cổng: một giấy có nhiều dòng vật tư, mỗi dòng có thể cấp cho một công ty khác nhau và đi trên một xe.
-- Ghi chú in ra theo mẫu "Cấp BĐVĐ xe 67C-122.98" (ứng dụng tự ghép, vẫn sửa tay được).

alter table public.gate_pass_items add column if not exists receiver_company_id uuid references public.companies(id);
alter table public.gate_pass_items add column if not exists plate_no text not null default '';

-- Lưu giấy (thêm mới khi p->>'id' rỗng). Khoá JSON trùng tên cột; thêm items:[{name, register_no, item_type, unit,
-- qty, remark, receiver_company_id, plate_no}], vehicles:[{plate_no, vehicle_type, is_crane, driver_name, driver_id_number, driver_address,
-- driver_phone, driver_company}]. Sửa giấy CĐT không đồng ý thì giấy quay về Nháp.
create or replace function public.save_gate_pass(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := nullif(p->>'id', '')::uuid;
  v_company uuid := nullif(p->>'company_id', '')::uuid;
  v_old gate_passes;
  v_no text := nullif(btrim(p->>'pass_no'), '');
  v_ctr text := coalesce(nullif(btrim(p->>'ctr_code'), ''), 'BDCC');
  v_seq int;
  v_from date := coalesce(nullif(p->>'bring_in_from', '')::date, current_date);
  v_to date := coalesce(nullif(p->>'bring_in_to', '')::date, nullif(p->>'bring_in_from', '')::date, current_date);
  v_req date := coalesce(nullif(p->>'request_date', '')::date, current_date);
  l jsonb;
  i int;
begin
  if v_id is not null then
    select * into v_old from gate_passes where id = v_id for update;
    if not found or not can_write_company(v_old.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
    if v_old.status not in ('draft', 'rejected') then raise exception 'GP_NOT_EDITABLE' using errcode = 'P0001'; end if;
    v_company := coalesce(v_company, v_old.company_id);
  end if;
  if v_company is null or not can_write_company(v_company) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if v_to < v_from then raise exception 'GP_BAD_DATES' using errcode = 'P0001'; end if;
  if jsonb_array_length(coalesce(p->'items', '[]')) = 0 then raise exception 'GP_EMPTY' using errcode = 'P0001'; end if;

  -- số giấy tự tăng theo mẫu 0001.MAT.BDCC.LP1PP.yyyymmdd (ngày mang vào) khi để trống
  perform pg_advisory_xact_lock(hashtext('gate_passes_no'));
  if v_no is null then
    v_seq := v_old.pass_seq;
    if v_seq is null then select coalesce(max(pass_seq), 0) + 1 into v_seq from gate_passes; end if;
    v_no := lpad(v_seq::text, 4, '0') || '.MAT.' || v_ctr || '.LP1PP.' || to_char(v_from, 'YYYYMMDD');
  else
    v_seq := coalesce(nullif(substring(v_no from '^(\d+)\.MAT\.'), '')::int, v_old.pass_seq);
  end if;
  if exists (select 1 from gate_passes where pass_no = v_no and id is distinct from v_id) then
    raise exception 'GP_DUPLICATE_NO' using errcode = 'P0001';
  end if;

  if v_id is null then
    insert into gate_passes (pass_no, pass_seq, company_id) values (v_no, v_seq, v_company) returning id into v_id;
  end if;
  update gate_passes set
    pass_no = v_no, pass_seq = v_seq, ctr_code = v_ctr, company_id = v_company,
    supplier_id = nullif(p->>'supplier_id', '')::uuid,
    request_date = v_req,
    contractor_name = coalesce(btrim(p->>'contractor_name'), ''),
    package_name = coalesce(btrim(p->>'package_name'), ''),
    requester_name = coalesce(btrim(p->>'requester_name'), ''),
    requester_position = coalesce(btrim(p->>'requester_position'), ''),
    requester_phone = coalesce(btrim(p->>'requester_phone'), ''),
    transport_means = coalesce(btrim(p->>'transport_means'), ''),
    bring_in_from = v_from, bring_in_to = v_to,
    bring_in_time = coalesce(btrim(p->>'bring_in_time'), ''),
    gate = coalesce(btrim(p->>'gate'), ''),
    visit_purpose = coalesce(btrim(p->>'visit_purpose'), ''),
    visitor_requester_name = coalesce(btrim(p->>'visitor_requester_name'), ''),
    visitor_requester_position = coalesce(btrim(p->>'visitor_requester_position'), ''),
    visitor_requester_company = coalesce(btrim(p->>'visitor_requester_company'), ''),
    visitor_requester_phone = coalesce(btrim(p->>'visitor_requester_phone'), ''),
    note = coalesce(btrim(p->>'note'), ''),
    status = 'draft', decided_at = null, decided_by = null
  where id = v_id;

  -- danh sách vật tư và xe được ghi lại toàn bộ mỗi lần lưu
  delete from gate_pass_items where pass_id = v_id;
  delete from gate_pass_vehicles where pass_id = v_id;
  i := 0;
  for l in select * from jsonb_array_elements(coalesce(p->'items', '[]')) loop
    if nullif(btrim(l->>'name'), '') is null then raise exception 'VALIDATION' using errcode = 'P0001'; end if;
    i := i + 1;
    insert into gate_pass_items (pass_id, line_no, name, register_no, item_type, unit, qty, remark, receiver_company_id, plate_no)
    values (v_id, i, btrim(l->>'name'), coalesce(btrim(l->>'register_no'), ''), coalesce(btrim(l->>'item_type'), ''),
            coalesce(btrim(l->>'unit'), ''), nullif(l->>'qty', '')::numeric, coalesce(btrim(l->>'remark'), ''),
            nullif(l->>'receiver_company_id', '')::uuid, upper(coalesce(btrim(l->>'plate_no'), '')));
  end loop;
  i := 0;
  for l in select * from jsonb_array_elements(coalesce(p->'vehicles', '[]')) loop
    if nullif(btrim(l->>'plate_no'), '') is null then raise exception 'VALIDATION' using errcode = 'P0001'; end if;
    i := i + 1;
    insert into gate_pass_vehicles (pass_id, line_no, plate_no, vehicle_type, is_crane, driver_name, driver_id_number,
                                    driver_address, driver_phone, driver_company)
    values (v_id, i, upper(regexp_replace(btrim(l->>'plate_no'), '\s+', ' ', 'g')), coalesce(btrim(l->>'vehicle_type'), ''),
            coalesce((l->>'is_crane')::boolean, false), coalesce(btrim(l->>'driver_name'), ''),
            coalesce(btrim(l->>'driver_id_number'), ''), coalesce(btrim(l->>'driver_address'), ''),
            coalesce(btrim(l->>'driver_phone'), ''), coalesce(btrim(l->>'driver_company'), ''));
  end loop;
  return v_id;
end $$;

grant execute on function public.save_gate_pass(jsonb) to authenticated;

-- ===== supabase/migrations/20261128000016_delivery_options.sql =====
-- Danh sách người nhận hàng và địa điểm giao hàng do quản trị cấu hình, chọn khi lập phiếu đề nghị.
-- company_id rỗng: dùng cho mọi công ty; có công ty: chỉ hiện cho phiếu của công ty đó.

do $$ begin
  create type public.delivery_option_kind as enum ('receiver', 'place');
exception when duplicate_object then null; end $$;

create table if not exists public.delivery_options (
  id uuid primary key default gen_random_uuid(),
  kind public.delivery_option_kind not null,
  value text not null check (btrim(value) <> ''),
  company_id uuid references public.companies(id) on delete cascade,
  -- mặc định: tự chọn sẵn khi lập phiếu mới
  is_default boolean not null default false,
  is_active boolean not null default true,
  sort_order int not null default 0,
  created_at timestamptz not null default now()
);
create unique index if not exists delivery_options_uniq
  on public.delivery_options (kind, coalesce(company_id, '00000000-0000-0000-0000-000000000000'::uuid), lower(btrim(value)));

alter table public.delivery_options enable row level security;
drop policy if exists delivery_options_read on public.delivery_options;
create policy delivery_options_read on public.delivery_options for select to authenticated using (true);
drop policy if exists delivery_options_admin on public.delivery_options;
create policy delivery_options_admin on public.delivery_options for all to authenticated
  using (public.has_role('admin')) with check (public.has_role('admin'));

-- giá trị ban đầu lấy theo mặc định đang dùng khi in đơn đặt hàng; quản trị sửa lại trong Quản trị > Danh mục
insert into public.delivery_options (kind, value, is_default)
select 'place', 'Ấp Thạnh Đức, xã Đại Ngãi, thành phố Cần Thơ', true
where not exists (select 1 from public.delivery_options where kind = 'place');
insert into public.delivery_options (kind, value, is_default)
select 'receiver', 'Trương Minh Thưởng - 0859000544', true
where not exists (select 1 from public.delivery_options where kind = 'receiver');

-- ===== supabase/migrations/20261128000017_permissions.sql =====
-- Phân quyền theo tính năng (Phân quyền) và quản lý người dùng tách riêng (Quản lý người dùng).
-- Mỗi vai trò là một danh sách quyền. profiles.roles vẫn chứa mã vai trò nên người dùng cũ giữ nguyên quyền:
--   viewer = Chỉ xem, requester = Lập phiếu, approver = Duyệt, admin = Quản trị (luôn có mọi quyền, không sửa được).
-- Chạy lại nhiều lần vẫn an toàn.

-- ---------- danh mục quyền ----------
create table if not exists public.app_permissions (
  code text primary key,
  feature text not null,
  label text not null,
  sort_order int not null default 0
);

insert into public.app_permissions (code, feature, label, sort_order) values
  ('requests.view',       'Phiếu đề nghị',   'Xem phiếu đề nghị', 10),
  ('requests.write',      'Phiếu đề nghị',   'Lập, sửa, nộp, huỷ phiếu và đính kèm hồ sơ', 11),
  ('requests.approve',    'Phiếu đề nghị',   'Duyệt phiếu (được chọn làm người duyệt, có tab Chờ tôi duyệt)', 12),
  ('po.view',             'Đơn đặt hàng',    'Xem đơn đặt hàng', 20),
  ('po.write',            'Đơn đặt hàng',    'Lập, sửa, nhận hàng, huỷ, xoá đơn', 21),
  ('materials.view',      'Vật tư và NCC',   'Xem vật tư, nhà cung cấp, bảng giá', 30),
  ('materials.write',     'Vật tư và NCC',   'Thêm, sửa, xoá vật tư, nhà cung cấp, bảng giá', 31),
  ('gate.view',           'Giấy vào cổng',   'Xem giấy vào cổng', 40),
  ('gate.write',          'Giấy vào cổng',   'Lập, sửa, nộp, ghi kết quả, huỷ giấy', 41),
  ('scope.all_companies', 'Phạm vi dữ liệu', 'Xem và lập chứng từ cho mọi công ty (không chỉ công ty của mình)', 50),
  ('admin.users',         'Quản trị',        'Quản lý người dùng: tạo, sửa, khoá, đặt lại mật khẩu', 60),
  ('admin.roles',         'Quản trị',        'Phân quyền: tạo và sửa vai trò', 61),
  ('admin.workflows',     'Quản trị',        'Sửa quy trình duyệt', 62),
  ('admin.catalog',       'Quản trị',        'Sửa danh mục chung (công ty, đơn vị, hạng mục)', 63)
on conflict (code) do update set feature = excluded.feature, label = excluded.label, sort_order = excluded.sort_order;

-- ---------- vai trò ----------
create table if not exists public.app_roles (
  code text primary key check (code ~ '^[a-z][a-z0-9_]{1,39}$'),
  name text not null check (btrim(name) <> ''),
  description text not null default '',
  permissions text[] not null default '{}',
  is_system boolean not null default false,
  sort_order int not null default 100,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- 4 vai trò cũ, quyền tương đương cách app đang chạy (chỉ thêm khi chưa có, không ghi đè vai trò đã chỉnh)
insert into public.app_roles (code, name, description, permissions, is_system, sort_order) values
  ('admin', 'Quản trị', 'Toàn quyền, không giới hạn công ty', '{}', true, 1),
  ('requester', 'Lập phiếu', 'Lập phiếu đề nghị, đơn đặt hàng, giấy vào cổng của công ty mình',
   '{requests.view,requests.write,po.view,po.write,materials.view,gate.view,gate.write}', true, 2),
  ('approver', 'Duyệt', 'Duyệt phiếu đề nghị theo quy trình',
   '{requests.view,requests.approve,po.view,materials.view,gate.view}', true, 3),
  ('viewer', 'Chỉ xem', 'Xem mọi mục, không sửa',
   '{requests.view,po.view,materials.view,gate.view}', true, 4)
on conflict (code) do nothing;

-- quyền của vai trò phải có trong danh mục; vai trò Quản trị không sửa quyền được
create or replace function public.app_roles_guard() returns trigger
language plpgsql set search_path = public as $$
declare bad text;
begin
  if tg_op = 'DELETE' then
    if old.is_system then raise exception 'ROLE_SYSTEM' using errcode = 'P0001'; end if;
    if exists (select 1 from profiles where old.code = any(roles)) then raise exception 'ROLE_IN_USE' using errcode = 'P0001'; end if;
    return old;
  end if;
  if tg_op = 'UPDATE' and new.code <> old.code then
    raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Không đổi được mã vai trò';
  end if;
  if new.code = 'admin' then new.permissions := '{}'; end if;
  select x into bad from unnest(new.permissions) x where x not in (select code from app_permissions) limit 1;
  if bad is not null then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Quyền không tồn tại: ' || bad; end if;
  new.permissions := array(select distinct x from unnest(new.permissions) x order by 1);
  if tg_op = 'INSERT' then new.is_system := false; else new.is_system := old.is_system; end if;
  new.updated_at := now();
  return new;
end $$;
drop trigger if exists app_roles_guard on public.app_roles;
create trigger app_roles_guard before insert or update or delete on public.app_roles
  for each row execute function public.app_roles_guard();

-- ---------- hàm kiểm tra quyền ----------
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select 'admin' = any(roles) from profiles where id = auth.uid() and is_active), false)
$$;

create or replace function public.has_perm(p text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from profiles pr
    where pr.id = auth.uid() and pr.is_active
      and ('admin' = any(pr.roles)
           or exists (select 1 from app_roles r where r.code = any(pr.roles) and p = any(r.permissions))))
$$;

-- danh sách quyền của người đang đăng nhập (giao diện dùng để ẩn/hiện menu, nút)
create or replace function public.my_permissions() returns text[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(a.code order by a.sort_order), '{}') from app_permissions a where has_perm(a.code)
$$;

-- giữ tên cũ cho các policy/hàm đang dùng: vai trò cũ quy về quyền tương ứng
create or replace function public.has_role(r text) returns boolean
language sql stable security definer set search_path = public as $$
  select case r
    when 'admin' then is_admin()
    when 'requester' then has_perm('requests.write')
    when 'approver' then has_perm('requests.approve')
    when 'viewer' then exists (select 1 from profiles where id = auth.uid() and is_active)
    else is_admin() or exists (select 1 from profiles where id = auth.uid() and is_active and r = any(roles))
  end
$$;

create or replace function public.auth_sees_all() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select u.sees_all_companies from profiles p join units u on u.id = p.unit_id
                   where p.id = auth.uid() and p.is_active), false)
      or has_perm('scope.all_companies')
$$;

-- quyền ghi chứng từ của công ty c cho tính năng f ('requests' | 'po' | 'gate')
create or replace function public.can_write_company(c uuid, f text) returns boolean
language sql stable security definer set search_path = public as $$
  select has_perm(f || '.write') and (c = auth_company() or has_perm('scope.all_companies'))
$$;
create or replace function public.can_write_company(c uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.can_write_company(c, 'requests')
$$;

-- Các hàm của Đơn đặt hàng / Giấy vào cổng / Quy trình duyệt: đổi kiểm tra quyền sang quyền riêng của tính năng,
-- giữ nguyên phần thân hàm đang chạy trên CSDL (chạy lại không đổi gì thêm).
do $$
declare f record; def text; feat text;
begin
  for f in select p.oid, p.proname from pg_proc p
           where p.pronamespace = 'public'::regnamespace
             and p.proname in ('save_purchase_order', 'receive_purchase_order', 'cancel_purchase_order', 'delete_purchase_order',
                               'reopen_purchase_order', 'save_po_print_info',
                               'save_gate_pass', 'submit_gate_pass', 'record_gate_pass_result', 'cancel_gate_pass', 'delete_gate_pass',
                               'save_workflow')
  loop
    def := pg_get_functiondef(f.oid);
    feat := case when f.proname like '%purchase_order%' or f.proname like '%po_%' then 'po' else 'gate' end;
    def := regexp_replace(def, 'can_write_company\(([^(),]+)\)', 'can_write_company(\1, ''' || feat || ''')', 'g');
    def := replace(def, 'has_role(''admin'')', 'has_perm(''admin.workflows'')');
    execute def;
  end loop;
end $$;

-- ---------- policy theo quyền ----------
do $$
declare t text;
begin
  foreach t in array array['companies', 'units', 'work_items'] loop
    execute format('drop policy if exists %I on public.%I', t || '_admin', t);
    execute format('create policy %I on public.%I for all to authenticated using (public.has_perm(''admin.catalog'')) with check (public.has_perm(''admin.catalog''))', t || '_admin', t);
  end loop;
  foreach t in array array['materials', 'suppliers', 'supplier_materials'] loop
    execute format('drop policy if exists %I on public.%I', t || '_admin', t);
    execute format('create policy %I on public.%I for all to authenticated using (public.has_perm(''materials.write'')) with check (public.has_perm(''materials.write''))', t || '_admin', t);
  end loop;
end $$;

drop policy if exists wf_admin_update on public.approval_workflows;
create policy wf_admin_update on public.approval_workflows for update to authenticated
  using (public.has_perm('admin.workflows')) with check (public.has_perm('admin.workflows'));
drop policy if exists deleg_admin on public.step_delegations;
create policy deleg_admin on public.step_delegations for all to authenticated
  using (public.has_perm('admin.workflows')) with check (public.has_perm('admin.workflows'));

alter table public.app_permissions enable row level security;
alter table public.app_roles enable row level security;
drop policy if exists app_permissions_read on public.app_permissions;
create policy app_permissions_read on public.app_permissions for select to authenticated using (true);
drop policy if exists app_roles_read on public.app_roles;
create policy app_roles_read on public.app_roles for select to authenticated using (true);
drop policy if exists app_roles_write on public.app_roles;
create policy app_roles_write on public.app_roles for all to authenticated
  using (public.has_perm('admin.roles')) with check (public.has_perm('admin.roles'));

-- ---------- người dùng ----------
-- vai trò của người dùng phải là vai trò đã định nghĩa (thay cho ràng buộc 4 vai trò cố định)
alter table public.profiles drop constraint if exists profiles_roles_check;

create or replace function public.profiles_roles_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare bad text;
begin
  new.roles := array(select distinct x from unnest(coalesce(new.roles, '{}')) x order by 1);
  if cardinality(new.roles) = 0 then new.roles := '{viewer}'; end if;
  select x into bad from unnest(new.roles) x where x not in (select code from app_roles) limit 1;
  if bad is not null then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Vai trò không tồn tại: ' || bad; end if;
  -- chỉ Quản trị mới gán/bỏ vai trò Quản trị hoặc sửa tài khoản Quản trị (khi có người đăng nhập)
  if auth.uid() is not null and not is_admin() then
    if 'admin' = any(new.roles) or (tg_op = 'UPDATE' and 'admin' = any(old.roles)) then
      raise exception 'NOT_ALLOWED' using errcode = '42501', detail = 'Chỉ quản trị mới sửa được tài khoản quản trị';
    end if;
  end if;
  return new;
end $$;
drop trigger if exists profiles_roles_guard on public.profiles;
create trigger profiles_roles_guard before insert or update of roles on public.profiles
  for each row execute function public.profiles_roles_guard();

drop policy if exists profiles_admin on public.profiles;
create policy profiles_admin on public.profiles for all to authenticated
  using (public.has_perm('admin.users')) with check (public.has_perm('admin.users'));

drop function if exists public.admin_list_users();
create function public.admin_list_users()
returns table (id uuid, email text, full_name text, "position" text, unit_id uuid, roles text[], is_active boolean,
               last_sign_in_at timestamptz, created_at timestamptz)
language plpgsql stable security definer set search_path = public, auth as $$
begin
  if not has_perm('admin.users') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  return query
    select p.id, u.email::text, p.full_name, p.position, p.unit_id, p.roles, p.is_active, u.last_sign_in_at, p.created_at
    from profiles p join auth.users u on u.id = p.id
    order by p.is_active desc, p.full_name, u.email;
end $$;

create or replace function public.admin_create_user(p_email text, p_password text, p_full_name text, p_position text,
                                                    p_unit uuid, p_roles text[])
returns uuid language plpgsql security definer set search_path = public, auth, extensions as $$
declare uid uuid := gen_random_uuid(); e text := lower(trim(p_email));
begin
  if not has_perm('admin.users') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if e !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Email không hợp lệ'; end if;
  if length(coalesce(p_password, '')) < 8 then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Mật khẩu cần ít nhất 8 ký tự'; end if;
  if exists (select 1 from auth.users where lower(email) = e) then raise exception 'DUPLICATE_EMAIL' using errcode = 'P0001'; end if;
  if 'admin' = any(coalesce(p_roles, '{}')) and not is_admin() then
    raise exception 'NOT_ALLOWED' using errcode = '42501', detail = 'Chỉ quản trị mới gán được vai trò Quản trị';
  end if;

  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, email_change, email_change_token_new, recovery_token)
  values ('00000000-0000-0000-0000-000000000000', uid, 'authenticated', 'authenticated', e, crypt(p_password, gen_salt('bf')), now(),
          '{"provider":"email","providers":["email"]}', jsonb_build_object('full_name', p_full_name), now(), now(), '', '', '', '');
  insert into auth.identities (provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
  values (uid::text, uid, jsonb_build_object('sub', uid::text, 'email', e, 'email_verified', true), 'email', now(), now(), now());

  -- trigger on_auth_user_created đã tạo profile; ghi đơn vị, chức vụ, vai trò
  update profiles set full_name = coalesce(p_full_name, ''), position = coalesce(p_position, ''), unit_id = p_unit,
                      roles = coalesce(nullif(p_roles, '{}'), '{viewer}')
  where id = uid;
  return uid;
end $$;

-- sửa hồ sơ + khoá/mở khoá (khoá thì chặn đăng nhập luôn)
create or replace function public.admin_update_user(p_user uuid, p_full_name text, p_position text, p_unit uuid,
                                                    p_roles text[], p_active boolean)
returns void language plpgsql security definer set search_path = public, auth as $$
begin
  if not has_perm('admin.users') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  update profiles set full_name = coalesce(p_full_name, ''), position = coalesce(p_position, ''), unit_id = p_unit,
                      roles = coalesce(nullif(p_roles, '{}'), '{viewer}'), is_active = coalesce(p_active, true)
  where id = p_user;
  if not found then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Không tìm thấy người dùng'; end if;
  update auth.users set banned_until = case when coalesce(p_active, true) then null else now() + interval '100 years' end,
                        updated_at = now()
  where id = p_user;
end $$;

create or replace function public.admin_set_password(p_user uuid, p_password text) returns void
language plpgsql security definer set search_path = public, auth, extensions as $$
begin
  if not has_perm('admin.users') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if not is_admin() and exists (select 1 from profiles where id = p_user and 'admin' = any(roles)) then
    raise exception 'NOT_ALLOWED' using errcode = '42501', detail = 'Chỉ quản trị mới đổi được mật khẩu tài khoản quản trị';
  end if;
  if length(coalesce(p_password, '')) < 8 then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Mật khẩu cần ít nhất 8 ký tự'; end if;
  update auth.users set encrypted_password = crypt(p_password, gen_salt('bf')), updated_at = now() where id = p_user;
  if not found then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Không tìm thấy người dùng'; end if;
end $$;

-- người dùng đã khoá từ trước cũng bị chặn đăng nhập
update auth.users u set banned_until = now() + interval '100 years'
from public.profiles p where p.id = u.id and not p.is_active and u.banned_until is null;

revoke execute on function public.admin_list_users, public.admin_create_user, public.admin_set_password,
  public.admin_update_user from anon, public;
grant execute on function public.admin_list_users, public.admin_create_user, public.admin_set_password,
  public.admin_update_user, public.has_perm, public.is_admin, public.my_permissions to authenticated;

-- ===== supabase/migrations/20261128000018_delivery_options_perm.sql =====
-- Người nhận hàng, địa điểm giao hàng nằm trong trang Danh mục chung nên dùng quyền admin.catalog như các danh mục khác.
drop policy if exists delivery_options_admin on public.delivery_options;
create policy delivery_options_admin on public.delivery_options for all to authenticated
  using (public.has_perm('admin.catalog')) with check (public.has_perm('admin.catalog'));

-- ===== supabase/migrations/20261128000019_material_baselines.sql =====
-- Lũy kế khối lượng vật tư đầu kỳ (đã báo nợ cho từng thầu phụ) làm căn cứ cột lũy kế trên phiếu đề nghị.
-- Lũy kế kỳ trước của một dòng = lũy kế đầu kỳ của công ty + các phiếu đã duyệt có ngày sau ngày chốt lũy kế.

-- tên bỏ dấu, chữ thường, gộp khoảng trắng (giống fold() trong src/lib/domain/material-match.ts)
create or replace function public.vn_fold(s text) returns text
language sql immutable parallel safe as $$
  select btrim(regexp_replace(regexp_replace(replace(lower(translate(normalize(coalesce(s, ''), NFC),
    'àáảãạăằắẳẵặâầấẩẫậèéẻẽẹêềếểễệìíỉĩịòóỏõọôồốổỗộơờớởỡợùúủũụưừứửữựỳýỷỹỵđÀÁẢÃẠĂẰẮẲẴẶÂẦẤẨẪẬÈÉẺẼẸÊỀẾỂỄỆÌÍỈĨỊÒÓỎÕỌÔỒỐỔỖỘƠỜỚỞỠỢÙÚỦŨỤƯỪỨỬỮỰỲÝỶỸỴĐ',
    'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyydaaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd')),
    '×', 'x'), '[^a-z0-9.,/x*%]+', ' ', 'g'), '\s+', ' ', 'g'))
$$;

-- tên bỏ phần chú thích trong ngoặc ở cuối: "Thép cây D10 CB500V (đơn giá theo kg)" → "thep cay d10 cb500v"
create or replace function public.vn_fold_base(s text) returns text
language sql immutable parallel safe as $$
  select public.vn_fold(regexp_replace(coalesce(s, ''), '\s*\([^()]*\)\s*$', ''))
$$;

create table if not exists public.material_baselines (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  supplier_code text not null default '',
  supplier_id uuid references public.suppliers(id) on delete set null,
  supplier_name text not null default '',
  material_id uuid references public.materials(id) on delete set null,
  name text not null,
  name_key text generated always as (public.vn_fold(name)) stored,
  unit text not null default '',
  qty numeric not null default 0,
  amount numeric,                         -- giá trị lũy kế trước thuế
  to_round int,                           -- đến đợt báo nợ
  as_of date,                             -- ngày cập nhật lũy kế: phiếu sau ngày này mới cộng thêm
  source text not null default '',
  imported_at timestamptz not null default now(),
  imported_by uuid references auth.users(id) default auth.uid()
);
create unique index if not exists material_baselines_uq on public.material_baselines (company_id, supplier_code, name_key);
create index if not exists material_baselines_material on public.material_baselines (company_id, material_id);
create index if not exists material_baselines_key on public.material_baselines (company_id, name_key);

alter table public.request_lines add column if not exists prev_qty numeric;

alter table public.material_baselines enable row level security;
drop policy if exists material_baselines_read on public.material_baselines;
create policy material_baselines_read on public.material_baselines for select to authenticated
  using (company_id = public.auth_company() or public.auth_sees_all() or public.has_perm('admin.catalog'));
-- ghi chỉ qua hàm import_material_baselines

-- Nạp lũy kế từ file JSON (định dạng luy_ke_khoi_luong_vat_tu_theo_thau_phu_import):
-- {xuat_ngay, nguon:{TV:..}, thau_phu:{TV:{vat_tu:[{ma_ncc, ten_ncc, ten_vat_tu, dvt, khoiluong_luy_ke,
--   gia_tri_luy_ke_truoc_thue, den_dot, ngay_cap_nhat:"dd/mm/yyyy"}]}}}
-- Mỗi công ty có trong file được thay toàn bộ lũy kế cũ. Không kiểm tra quyền: chỉ gọi từ SQL Editor hoặc hàm bọc bên dưới.
create or replace function public._load_material_baselines(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare k text; c uuid; n int := 0; matched int := 0; unknown text[] := '{}'; done text[] := '{}';
begin
  if p is null or jsonb_typeof(p->'thau_phu') <> 'object' then
    raise exception 'VALIDATION' using errcode = 'P0001', detail = 'File không đúng định dạng lũy kế (thiếu thau_phu)';
  end if;
  for k in select jsonb_object_keys(p->'thau_phu') loop
    select id into c from companies where code = k;
    if c is null then unknown := unknown || k; continue; end if;
    delete from material_baselines where company_id = c;
    insert into material_baselines (company_id, supplier_code, supplier_id, supplier_name, material_id, name, unit, qty, amount,
                                    to_round, as_of, source)
    select distinct on (x.ncc, vn_fold(x.ten)) c, x.ncc, s.id, x.ten_ncc, m.id, x.ten, x.dvt, x.qty, x.amount, x.dot, x.ngay,
           coalesce(p->'nguon'->>k, '') || case when p ? 'xuat_ngay' then ' (xuất ' || (p->>'xuat_ngay') || ')' else '' end
    from (
      select btrim(coalesce(v->>'ma_ncc', '')) ncc, btrim(coalesce(v->>'ten_ncc', '')) ten_ncc,
             btrim(regexp_replace(v->>'ten_vat_tu', '\s+', ' ', 'g')) ten, btrim(coalesce(v->>'dvt', '')) dvt,
             coalesce((v->>'khoiluong_luy_ke')::numeric, 0) qty, (v->>'gia_tri_luy_ke_truoc_thue')::numeric amount,
             (v->>'den_dot')::int dot,
             case when v->>'ngay_cap_nhat' ~ '^\d{1,2}/\d{1,2}/\d{4}$' then to_date(v->>'ngay_cap_nhat', 'DD/MM/YYYY')
                  when v->>'ngay_cap_nhat' ~ '^\d{4}-\d{2}-\d{2}' then (left(v->>'ngay_cap_nhat', 10))::date end ngay
      from jsonb_array_elements(coalesce(p->'thau_phu'->k->'vat_tu', '[]')) v
      where coalesce(btrim(v->>'ten_vat_tu'), '') <> ''
    ) x
    left join suppliers s on s.code = x.ncc
    -- tìm vật tư trong danh mục: ưu tiên vật tư của đúng NCC, tên đúng trước tên bỏ chú thích trong ngoặc
    left join lateral (
      select m.id from materials m
      where vn_fold(m.name) = vn_fold(x.ten) or vn_fold_base(m.name) = vn_fold_base(x.ten)
         or exists (select 1 from unnest(m.aliases) a where vn_fold(a) = vn_fold(x.ten) or vn_fold_base(a) = vn_fold_base(x.ten))
      order by (s.id is not null and exists (select 1 from supplier_materials sm where sm.material_id = m.id and sm.supplier_id = s.id)) desc,
               (vn_fold(m.name) = vn_fold(x.ten) or exists (select 1 from unnest(m.aliases) a where vn_fold(a) = vn_fold(x.ten))) desc,
               m.name
      limit 1
    ) m on true
    order by x.ncc, vn_fold(x.ten), x.ngay desc nulls last, x.dot desc nulls last
    on conflict (company_id, supplier_code, name_key) do update
      set qty = excluded.qty, amount = excluded.amount, to_round = excluded.to_round, as_of = excluded.as_of;
    done := done || k;
  end loop;
  select count(*), count(material_id) into n, matched from material_baselines b join companies co on co.id = b.company_id
  where co.code = any(done);
  return jsonb_build_object('companies', to_jsonb(done), 'rows', n, 'matched', matched, 'unknown_companies', to_jsonb(unknown));
end $$;

create or replace function public.import_material_baselines(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not has_perm('admin.catalog') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  return _load_material_baselines(p);
end $$;

-- Lũy kế kỳ trước của từng dòng phiếu (không kiểm tra quyền; dùng trong submit_request và hàm bọc request_cumulative)
-- prev_qty: theo ĐVT của dòng; phiếu thép: prev_pcs (cây), prev_kg (kg), quy đổi qua chiều dài cây × đơn trọng.
create or replace function public._request_cumulative(p_request uuid)
returns table (line_id uuid, prev_qty numeric, prev_pcs numeric, prev_kg numeric, base_qty numeric, base_as_of date)
language sql stable security definer set search_path = public as $$
  with r as (select * from requests where id = p_request),
  l as (
    select l.id, l.material_id, l.bar_length_m * l.unit_weight kpb,
           vn_fold(l.name) k1, vn_fold(coalesce(m.name, l.name)) k2, vn_fold_base(l.name) k3
    from request_lines l left join materials m on m.id = l.material_id
    where l.request_id = p_request
  ),
  b as (
    select l.id, max(b.as_of) as_of, sum(b.qty) qty,
           sum(case vn_fold(b.unit) when 'kg' then b.qty when 'tan' then b.qty * 1000 when 'cay' then b.qty * l.kpb end) kg,
           sum(case vn_fold(b.unit) when 'cay' then b.qty when 'kg' then b.qty / nullif(l.kpb, 0)
                                    when 'tan' then b.qty * 1000 / nullif(l.kpb, 0) end) pcs
    from l join r on true
    join material_baselines b on b.company_id = r.company_id
    left join materials bm on bm.id = b.material_id
    where ((l.material_id is not null and b.material_id = l.material_id) or b.name_key in (l.k1, l.k2)
           or vn_fold(bm.name) in (l.k1, l.k2) or vn_fold_base(b.name) = l.k3)
    group by l.id
  ),
  o as (
    select l.id, sum(coalesce(o.qty_approved, o.qty_requested)) qty, sum(coalesce(o.kg_approved, o.kg_requested)) kg
    from l join r on true left join b on b.id = l.id
    join request_lines o on o.request_id <> r.id
      and ((l.material_id is not null and o.material_id = l.material_id) or vn_fold(o.name) in (l.k1, l.k2))
    join requests orq on orq.id = o.request_id
    where orq.company_id = r.company_id and orq.form_type = r.form_type
      and orq.status in ('approved', 'ordered', 'delivered') and orq.request_date <= r.request_date
      -- đã có lũy kế đầu kỳ: chỉ cộng phiếu sau ngày chốt, trên mọi gói thầu (lũy kế tính cho cả công ty);
      -- chưa có: như trước, phiếu thép tính theo cùng gói thầu
      and (case when b.id is not null then b.as_of is null or orq.request_date > b.as_of
                else r.form_type <> 'steel' or orq.work_item_id is not distinct from r.work_item_id end)
    group by l.id
  )
  select l.id,
         coalesce(b.qty, 0) + coalesce(o.qty, 0),
         round(coalesce(b.pcs, 0)) + coalesce(o.qty, 0),
         round(coalesce(b.kg, 0)) + coalesce(o.kg, 0),
         b.qty, b.as_of
  from l left join b on b.id = l.id left join o on o.id = l.id
$$;

-- dùng cho phiếu nháp (chưa chụp lũy kế): người xem được phiếu mới xem được
create or replace function public.request_cumulative(p_request uuid)
returns table (line_id uuid, prev_qty numeric, prev_pcs numeric, prev_kg numeric, base_qty numeric, base_as_of date)
language sql stable security definer set search_path = public as $$
  select c.* from public._request_cumulative(p_request) c
  where exists (select 1 from requests r where r.id = p_request and can_view_request(r))
$$;

revoke execute on function public._load_material_baselines(jsonb), public._request_cumulative(uuid) from public, anon, authenticated;
grant execute on function public.import_material_baselines(jsonb), public.request_cumulative(uuid) to authenticated;

-- submit_request: chụp lũy kế kỳ trước cho mọi loại phiếu (trước đây chỉ phiếu thép)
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

  update request_lines l set prev_qty = c.prev_qty,
    prev_pcs = case when r.form_type = 'steel' then c.prev_pcs end,
    prev_kg = case when r.form_type = 'steel' then c.prev_kg end
  from _request_cumulative(p_request) c where c.line_id = l.id;

  update requests set status = 'in_review', workflow_id = wf, current_step_order = first_step, return_reason = null
  where id = p_request returning * into r;
  insert into approval_actions (request_id, step_order, step_name, action) values (p_request, null, null, 'submit');
  perform notify_step(p_request);
  return r;
end $$;

-- ===== supabase/migrations/20261129000020_contracts.sql =====
-- Spec 002 — phần nền: quyền mới (hợp đồng NCC, nạp tracking, khối lượng) và bảng cài đặt chung.
-- Bảng hợp đồng được thêm ở US2. Chạy lại nhiều lần vẫn an toàn.

insert into public.app_permissions (code, feature, label, sort_order) values
  ('contracts.view',  'Hợp đồng NCC',     'Xem hợp đồng, file scan', 32),
  ('contracts.write', 'Hợp đồng NCC',     'Tạo, sửa, huỷ hợp đồng; gắn đơn đặt hàng', 33),
  ('tracking.import', 'Dữ liệu tracking', 'Nạp tracking, ghép mã NCC/vật tư', 34),
  ('volume.view',     'Khối lượng',       'Xem dashboard khối lượng và giá trị báo nợ', 35)
on conflict (code) do update set feature = excluded.feature, label = excluded.label, sort_order = excluded.sort_order;

-- vai trò hệ thống: chỉ thêm quyền còn thiếu, giữ nguyên các quyền đã chỉnh
update public.app_roles r
set permissions = array(select distinct x from unnest(r.permissions || v.add) x order by 1)
from (values ('requester', '{contracts.view,volume.view}'::text[]),
             ('approver',  '{contracts.view,volume.view}'::text[]),
             ('viewer',    '{contracts.view,volume.view}'::text[])) v(code, add)
where r.code = v.code and r.is_system and not (r.permissions @> v.add);

-- ---------- cài đặt chung ----------
create table if not exists public.app_settings (
  key text primary key,
  value jsonb not null,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id) default auth.uid()
);
insert into public.app_settings (key, value) values ('contract_expiring_days', '30')
on conflict (key) do nothing;

alter table public.app_settings enable row level security;
drop policy if exists app_settings_read on public.app_settings;
create policy app_settings_read on public.app_settings for select to authenticated using (true);
drop policy if exists app_settings_write on public.app_settings;
create policy app_settings_write on public.app_settings for update to authenticated
  using (public.has_perm('admin.catalog')) with check (public.has_perm('admin.catalog'));
grant select, update on public.app_settings to authenticated;

-- ===== supabase/migrations/20261129000021_tracking_import.sql =====
-- Spec 002 / US1 — Nạp tracking (Du lieu luy ke) vào app: lần cấp hàng, dòng báo nợ, lũy kế đầu kỳ.
-- Luồng: tracking_import_stage (xem trước, chưa ghi bảng thật) → ghép mã NCC/vật tư → tracking_import_apply.
-- Chạy lại nhiều lần vẫn an toàn.

-- ---------- bảng ----------
create table if not exists public.tracking_imports (
  id bigint generated always as identity primary key,
  status text not null default 'staged' check (status in ('staged', 'applied', 'discarded', 'failed')),
  file_name text not null default '',
  storage_path text,
  versions jsonb not null default '{}',
  summary jsonb not null default '{}',
  created_at timestamptz not null default now(),
  created_by uuid references auth.users(id) default auth.uid(),
  applied_at timestamptz,
  applied_by uuid references auth.users(id)
);
create index if not exists tracking_imports_status on public.tracking_imports (status, created_by);

create table if not exists public.tracking_supplier_map (
  ma_ncc text primary key,
  supplier_id uuid not null references public.suppliers(id) on delete cascade,
  confirmed_by uuid references auth.users(id) default auth.uid(),
  confirmed_at timestamptz not null default now()
);

create table if not exists public.tracking_material_map (
  ma_ncc text not null,
  name_key text not null,
  material_id uuid not null references public.materials(id) on delete cascade,
  confirmed_by uuid references auth.users(id) default auth.uid(),
  confirmed_at timestamptz not null default now(),
  primary key (ma_ncc, name_key)
);

create table if not exists public.tracking_catalog_aliases (
  ma_ncc text not null,
  alias_key text not null,
  standard_name text not null,
  unit text not null default '',
  source_file text not null default '',
  primary key (ma_ncc, alias_key)
);

create table if not exists public.tracking_debit_lines (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  round_no int not null,
  ma_ncc text not null,
  supplier_name text not null default '',
  supplier_id uuid references public.suppliers(id) on delete set null,
  item_name text not null,
  name_key text generated always as (public.vn_fold(item_name)) stored,
  occurrence int not null default 1,
  material_id uuid references public.materials(id) on delete set null,
  unit text not null default '',
  doc_date date,
  qty_period numeric not null default 0,
  qty_cum numeric not null default 0,
  amount_period numeric not null default 0,
  amount_cum numeric not null default 0,
  state text not null default 'active' check (state in ('active', 'removed')),
  first_import_id bigint references public.tracking_imports(id),
  last_import_id bigint references public.tracking_imports(id),
  unique (company_id, round_no, ma_ncc, name_key, occurrence)
);
create index if not exists tracking_debit_lines_supplier on public.tracking_debit_lines (company_id, ma_ncc, round_no);
create index if not exists tracking_debit_lines_material on public.tracking_debit_lines (material_id);

create table if not exists public.tracking_supply_events (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  ma_ncc text not null,
  supplier_name text not null default '',
  supplier_id uuid references public.suppliers(id) on delete set null,
  seq_cum int not null,
  round_no int,
  seq_in_round int,
  request_no text not null default '',
  request_date date,
  note text not null default '',
  needs_check boolean not null default false,
  state text not null default 'active' check (state in ('active', 'removed')),
  first_import_id bigint references public.tracking_imports(id),
  last_import_id bigint references public.tracking_imports(id),
  unique (company_id, ma_ncc, seq_cum)
);
create index if not exists tracking_supply_events_supplier on public.tracking_supply_events (supplier_id);

-- staging: cùng cột với bảng thật + import_id; không có quyền đọc trực tiếp, chỉ qua hàm
create table if not exists public.tracking_stage_debit_lines (
  import_id bigint not null references public.tracking_imports(id) on delete cascade,
  company_id uuid not null,
  round_no int not null,
  ma_ncc text not null,
  supplier_name text not null default '',
  supplier_id uuid,
  item_name text,
  name_key text,
  occurrence int not null default 1,
  material_id uuid,
  unit text not null default '',
  doc_date date,
  qty_period numeric not null default 0,
  qty_cum numeric not null default 0,
  amount_period numeric not null default 0,
  amount_cum numeric not null default 0,
  source_row int
);
create index if not exists tracking_stage_debit_lines_imp on public.tracking_stage_debit_lines (import_id);

create table if not exists public.tracking_stage_supply_events (
  import_id bigint not null references public.tracking_imports(id) on delete cascade,
  company_id uuid not null,
  ma_ncc text not null,
  supplier_name text not null default '',
  supplier_id uuid,
  seq_cum int not null,
  round_no int,
  seq_in_round int,
  request_no text not null default '',
  request_date date,
  note text not null default '',
  needs_check boolean not null default false,
  source_row int
);
create index if not exists tracking_stage_supply_events_imp on public.tracking_stage_supply_events (import_id);

create table if not exists public.tracking_stage_ncc_info (
  import_id bigint not null references public.tracking_imports(id) on delete cascade,
  ma_ncc text not null,
  file text not null default '',
  full_name text,
  address text,
  tax_code text,
  representative text,
  contract_no text,
  contract_signed_date date,
  note text,
  primary key (import_id, ma_ncc)
);

create table if not exists public.tracking_stage_catalog (
  import_id bigint not null references public.tracking_imports(id) on delete cascade,
  ma_ncc text not null,
  alias_key text not null,
  standard_name text not null,
  unit text not null default '',
  source_file text not null default '',
  primary key (import_id, ma_ncc, alias_key)
);

-- ---------- quyền đọc ----------
alter table public.tracking_imports enable row level security;
alter table public.tracking_supplier_map enable row level security;
alter table public.tracking_material_map enable row level security;
alter table public.tracking_catalog_aliases enable row level security;
alter table public.tracking_debit_lines enable row level security;
alter table public.tracking_supply_events enable row level security;
alter table public.tracking_stage_debit_lines enable row level security;
alter table public.tracking_stage_supply_events enable row level security;
alter table public.tracking_stage_ncc_info enable row level security;
alter table public.tracking_stage_catalog enable row level security;

drop policy if exists tracking_imports_read on public.tracking_imports;
create policy tracking_imports_read on public.tracking_imports for select to authenticated
  using (public.has_perm('tracking.import'));
drop policy if exists tracking_supplier_map_read on public.tracking_supplier_map;
create policy tracking_supplier_map_read on public.tracking_supplier_map for select to authenticated
  using (public.has_perm('tracking.import') or public.has_perm('volume.view'));
drop policy if exists tracking_material_map_read on public.tracking_material_map;
create policy tracking_material_map_read on public.tracking_material_map for select to authenticated
  using (public.has_perm('tracking.import') or public.has_perm('volume.view'));
drop policy if exists tracking_catalog_aliases_read on public.tracking_catalog_aliases;
create policy tracking_catalog_aliases_read on public.tracking_catalog_aliases for select to authenticated
  using (public.has_perm('tracking.import') or public.has_perm('volume.view'));
drop policy if exists tracking_debit_lines_read on public.tracking_debit_lines;
create policy tracking_debit_lines_read on public.tracking_debit_lines for select to authenticated
  using (public.has_perm('volume.view') and (company_id = public.auth_company() or public.auth_sees_all()));
drop policy if exists tracking_supply_events_read on public.tracking_supply_events;
create policy tracking_supply_events_read on public.tracking_supply_events for select to authenticated
  using (public.has_perm('volume.view') and (company_id = public.auth_company() or public.auth_sees_all()));
-- ghi chỉ qua các hàm tracking_* bên dưới; bảng staging không có policy nên không đọc trực tiếp được

-- ---------- ghép NCC, vật tư ----------
drop function if exists public._tracking_match_material(uuid, text);

-- gợi ý NCC trong danh mục cho một mã tracking: đã ghép → mã trùng → tên trùng (tên đầy đủ trong ncc_info hoặc tên trong file)
create or replace function public._tracking_suggest_supplier(p_ma text, p_names text[]) returns table (id uuid, how text)
language sql stable security definer set search_path = public as $$
  (select m.supplier_id, 'map' from tracking_supplier_map m where m.ma_ncc = p_ma
   union all
   select s.id, 'code' from suppliers s where lower(btrim(s.code)) = lower(btrim(p_ma))
   union all
   select s.id, 'name' from suppliers s
   where vn_fold(s.name) in (select vn_fold(n) from unnest(p_names) n where coalesce(btrim(n), '') <> ''))
  limit 1
$$;

-- gán NCC, vật tư, ĐVT, cờ cần kiểm tra cho dữ liệu đang xem trước (gọi lại sau mỗi lần ghép tay)
create or replace function public._tracking_resolve(p_import bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  -- NCC: chỉ nhận tự động khi đã ghép hoặc trùng mã; trùng tên chỉ là gợi ý chờ xác nhận
  with m as (
    select x.ma_ncc, (select g.id from _tracking_suggest_supplier(x.ma_ncc, '{}') g where g.how in ('map', 'code')) id
    from (select ma_ncc from tracking_stage_debit_lines where import_id = p_import
          union select ma_ncc from tracking_stage_supply_events where import_id = p_import) x
  ), a as (
    update tracking_stage_debit_lines l set supplier_id = m.id from m
    where l.import_id = p_import and l.ma_ncc = m.ma_ncc and l.supplier_id is distinct from m.id returning 1
  )
  update tracking_stage_supply_events e set supplier_id = m.id from m
  where e.import_id = p_import and e.ma_ncc = m.ma_ncc and e.supplier_id is distinct from m.id;

  -- vật tư: ghép tay → tên trong danh mục app → tên chuẩn theo danh_muc_vat_tu của NCC; ĐVT theo danh_muc trước (R5).
  -- Thứ tự ghép giống _load_material_baselines nhưng tính khoá tên một lần rồi nối bằng phép bằng (nhanh với vài nghìn dòng).
  with cat as (
    select ma_ncc, alias_key, standard_name, unit from tracking_stage_catalog where import_id = p_import
    union all
    select a.ma_ncc, a.alias_key, a.standard_name, a.unit from tracking_catalog_aliases a
    where not exists (select 1 from tracking_stage_catalog s where s.import_id = p_import and s.ma_ncc = a.ma_ncc)
  ),
  k as (
    select distinct on (l.ma_ncc, l.name_key) l.ma_ncc, l.name_key, l.item_name, l.supplier_id
    from tracking_stage_debit_lines l where l.import_id = p_import order by l.ma_ncc, l.name_key, l.source_row
  ),
  kc as (
    select k.*, c.standard_name, c.unit cat_unit from k
    left join lateral (
      select c.standard_name, c.unit from cat c
      where c.ma_ncc = k.ma_ncc and c.alias_key in (k.name_key, vn_fold_base(k.item_name))
      order by c.alias_key = k.name_key desc limit 1
    ) c on true
  ),
  -- tên cần tìm: tên trong file (ưu tiên 0), tên chuẩn danh_muc (ưu tiên 1)
  q as (
    select ma_ncc, name_key, supplier_id, 0 src, vn_fold(item_name) qk, vn_fold_base(item_name) qb from kc
    union all
    select ma_ncc, name_key, supplier_id, 1, vn_fold(standard_name), vn_fold_base(standard_name) from kc where standard_name is not null
  ),
  mk as (
    select m.id, m.name, m.is_active, vn_fold(m.name) mk, vn_fold_base(m.name) mb from materials m
    union all
    select m.id, m.name, m.is_active, vn_fold(a), vn_fold_base(a) from materials m cross join unnest(m.aliases) a
  ),
  cand as (
    select q.ma_ncc, q.name_key, q.supplier_id, q.src, mk.id, mk.name, mk.is_active, mk.mk = q.qk exact
    from q join mk on mk.mk = q.qk
    union all
    select q.ma_ncc, q.name_key, q.supplier_id, q.src, mk.id, mk.name, mk.is_active, false
    from q join mk on mk.mb = q.qb and q.qb <> ''
  ),
  best as (
    select distinct on (c.ma_ncc, c.name_key) c.ma_ncc, c.name_key, c.id
    from cand c
    order by c.ma_ncc, c.name_key, c.src,
             (c.supplier_id is not null and exists (select 1 from supplier_materials sm
                                                     where sm.material_id = c.id and sm.supplier_id = c.supplier_id)) desc,
             c.exact desc, c.is_active desc, c.name
  ),
  r as (
    select kc.ma_ncc, kc.name_key, kc.cat_unit, coalesce(mm.material_id, best.id) material_id
    from kc
    left join tracking_material_map mm on mm.ma_ncc = kc.ma_ncc and mm.name_key = kc.name_key
    left join best on best.ma_ncc = kc.ma_ncc and best.name_key = kc.name_key
  )
  update tracking_stage_debit_lines l
  set material_id = r.material_id,
      unit = coalesce(nullif(r.cat_unit, ''), (select m.unit from materials m where m.id = r.material_id), '')
  from r where l.import_id = p_import and l.ma_ncc = r.ma_ncc and l.name_key = r.name_key;

  -- lần cấp cần kiểm tra: ghi chú yêu cầu đối chiếu, hoặc N trùng/không nối tiếp trong (thầu phụ, NCC)
  update tracking_stage_supply_events e
  set needs_check = vn_fold(e.note) like '%doi chieu%'
                    or g.dup or g.gap
  from (select company_id, ma_ncc,
               count(*) <> count(distinct seq_cum) dup,
               max(seq_cum) <> count(distinct seq_cum) or min(seq_cum) <> 1 gap
        from tracking_stage_supply_events where import_id = p_import group by company_id, ma_ncc) g
  where e.import_id = p_import and e.company_id = g.company_id and e.ma_ncc = g.ma_ncc;
end $$;

-- ---------- xem trước ----------
create or replace function public._tracking_preview(p_import bigint) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare imp tracking_imports; dl jsonb; ev jsonb; us jsonb; um jsonb; ni jsonb; be jsonb;
        ev_scope boolean;
begin
  select * into imp from tracking_imports where id = p_import;
  ev_scope := imp.versions ? 'lan_cap';

  -- dòng báo nợ: so với bảng thật theo khoá, chỉ trong các công ty có file
  with s as (select * from tracking_stage_debit_lines where import_id = p_import),
  cos as (select distinct company_id from s),
  cmp as (
    select case when t.id is null then 'new'
                when t.state = 'removed'
                  or (t.item_name, t.supplier_name, t.doc_date, t.qty_period, t.qty_cum, t.amount_period, t.amount_cum, t.unit,
                      t.supplier_id, t.material_id)
                     is distinct from (s.item_name, s.supplier_name, s.doc_date, s.qty_period, s.qty_cum, s.amount_period,
                                       s.amount_cum, s.unit, s.supplier_id, s.material_id) then 'changed'
                else 'unchanged' end k
    from s left join tracking_debit_lines t
      on t.company_id = s.company_id and t.round_no = s.round_no and t.ma_ncc = s.ma_ncc
     and t.name_key = s.name_key and t.occurrence = s.occurrence
    union all
    select 'removed' from tracking_debit_lines t
    where t.state = 'active' and t.company_id in (select company_id from cos)
      and not exists (select 1 from s where s.company_id = t.company_id and s.round_no = t.round_no and s.ma_ncc = t.ma_ncc
                                        and s.name_key = t.name_key and s.occurrence = t.occurrence)
  )
  select jsonb_build_object('new', count(*) filter (where k = 'new'), 'changed', count(*) filter (where k = 'changed'),
                            'unchanged', count(*) filter (where k = 'unchanged'), 'removed', count(*) filter (where k = 'removed'))
  into dl from cmp;

  -- lần cấp: phạm vi = công ty có file báo nợ hoặc có trong file lần cấp (khi có file lần cấp)
  with s as (select distinct on (company_id, ma_ncc, seq_cum) * from tracking_stage_supply_events where import_id = p_import
             order by company_id, ma_ncc, seq_cum, source_row),
  cos as (select company_id from tracking_stage_debit_lines where import_id = p_import
          union select company_id from tracking_stage_supply_events where import_id = p_import),
  cmp as (
    select case when t.id is null then 'new'
                when t.state = 'removed'
                  or (t.round_no, t.seq_in_round, t.request_no, t.request_date, t.note, t.needs_check, t.supplier_name, t.supplier_id)
                     is distinct from (s.round_no, s.seq_in_round, s.request_no, s.request_date, s.note, s.needs_check,
                                       s.supplier_name, s.supplier_id) then 'changed'
                else 'unchanged' end k
    from s left join tracking_supply_events t on t.company_id = s.company_id and t.ma_ncc = s.ma_ncc and t.seq_cum = s.seq_cum
    union all
    select 'removed' from tracking_supply_events t
    where ev_scope and t.state = 'active' and t.company_id in (select company_id from cos)
      and not exists (select 1 from s where s.company_id = t.company_id and s.ma_ncc = t.ma_ncc and s.seq_cum = t.seq_cum)
  )
  select jsonb_build_object('new', count(*) filter (where k = 'new'), 'changed', count(*) filter (where k = 'changed'),
                            'unchanged', count(*) filter (where k = 'unchanged'), 'removed', count(*) filter (where k = 'removed'))
  into ev from cmp;

  -- mã NCC chưa ghép, kèm gợi ý theo tên
  select coalesce(jsonb_agg(jsonb_build_object('maNcc', x.ma_ncc, 'tenNcc', x.ten,
           'suggestion', (select jsonb_build_object('id', s.id, 'name', s.name)
                          from _tracking_suggest_supplier(x.ma_ncc, array[x.ten, n.full_name]) g join suppliers s on s.id = g.id))
         order by x.ma_ncc), '[]')
  into us
  from (select ma_ncc, max(supplier_name) ten from (
          select ma_ncc, supplier_name, supplier_id from tracking_stage_debit_lines where import_id = p_import
          union all select ma_ncc, supplier_name, supplier_id from tracking_stage_supply_events where import_id = p_import) u
        group by ma_ncc having bool_and(supplier_id is null)) x
  left join tracking_stage_ncc_info n on n.import_id = p_import and n.ma_ncc = x.ma_ncc;

  -- tên vật tư chưa khớp danh mục
  select coalesce(jsonb_agg(jsonb_build_object('maNcc', ma_ncc, 'itemName', item_name, 'count', n, 'suggestion', null)
         order by ma_ncc, item_name), '[]')
  into um
  from (select ma_ncc, min(item_name) item_name, count(*) n from tracking_stage_debit_lines
        where import_id = p_import and material_id is null group by ma_ncc, name_key) x;

  -- ncc_info: các trường đang trống của NCC đã ghép có thể điền
  select coalesce(jsonb_agg(jsonb_build_object('maNcc', n.ma_ncc, 'supplierId', s.id,
           'fillFields', to_jsonb(array_remove(array[
              case when s.id is not null and n.address is not null and btrim(s.address) = '' then 'address' end,
              case when s.id is not null and n.tax_code is not null and coalesce(btrim(s.tax_code), '') = '' then 'tax_code' end,
              case when s.id is not null and n.representative is not null and btrim(s.contact_name) = '' then 'contact_name' end,
              case when s.id is not null and n.contract_no is not null and btrim(s.contract_no) = '' then 'contract_no' end], null)),
           'values', jsonb_build_object('address', n.address, 'tax_code', n.tax_code, 'contact_name', n.representative,
                                        'contract_no', n.contract_no, 'contract_signed_date', n.contract_signed_date,
                                        'full_name', n.full_name),
           'createContract', null, 'note', n.note) order by n.ma_ncc), '[]')
  into ni
  from tracking_stage_ncc_info n
  left join lateral (select g.id from _tracking_suggest_supplier(n.ma_ncc, '{}') g where g.how in ('map', 'code')) g on true
  left join suppliers s on s.id = g.id
  where n.import_id = p_import;

  -- lỗi chặn: trùng khoá lần cấp
  select coalesce(jsonb_agg(jsonb_build_object('code', 'TRACKING_DUPLICATE_EVENT',
           'message', format('%s – %s: lần cấp thứ %s xuất hiện %s lần', c.code, d.ma_ncc, d.seq_cum, d.n))), '[]')
  into be
  from (select company_id, ma_ncc, seq_cum, count(*) n from tracking_stage_supply_events where import_id = p_import
        group by 1, 2, 3 having count(*) > 1) d join companies c on c.id = d.company_id;

  return jsonb_build_object(
    'importId', p_import, 'versions', imp.versions, 'debitLines', dl, 'supplyEvents', ev,
    'unmatchedSuppliers', us, 'unmatchedMaterials', um, 'nccInfo', ni, 'alerts', '[]'::jsonb,
    'warnings', coalesce(imp.summary->'warnings', '[]'), 'blockingErrors', be);
end $$;

-- bản xem trước của chính người gọi, còn hạn 24 giờ
create or replace function public._tracking_own_import(p_import bigint) returns tracking_imports
language plpgsql security definer set search_path = public as $$
declare imp tracking_imports;
begin
  if not has_perm('tracking.import') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  select * into imp from tracking_imports where id = p_import for update;
  if not found or imp.status <> 'staged' or imp.created_by is distinct from auth.uid()
     or imp.created_at < now() - interval '24 hours' then
    raise exception 'TRACKING_STALE' using errcode = 'P0001';
  end if;
  return imp;
end $$;

create or replace function public._tracking_cleanup() returns void
language plpgsql security definer set search_path = public as $$
declare i bigint;
begin
  -- bản xem trước quá 24 giờ, hoặc bản cũ của người đang nạp (mỗi người một bản) → huỷ, xoá staging
  for i in update tracking_imports set status = 'discarded'
           where status = 'staged' and (created_at < now() - interval '24 hours' or created_by = auth.uid())
           returning id loop
    perform _tracking_clear_stage(i);
  end loop;
end $$;

create or replace function public._tracking_clear_stage(p_import bigint) returns void
language sql security definer set search_path = public as $$
  delete from tracking_stage_debit_lines where import_id = p_import;
  delete from tracking_stage_supply_events where import_id = p_import;
  delete from tracking_stage_ncc_info where import_id = p_import;
  delete from tracking_stage_catalog where import_id = p_import;
$$;

-- ---------- RPC ----------
-- p: TrackingPayload (contracts/tracking-import.md §2). Ghi staging, trả TrackingPreview.
create or replace function public.tracking_import_stage(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  if not has_perm('tracking.import') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if p is null or jsonb_typeof(p->'debitLines') <> 'array' or jsonb_array_length(p->'debitLines') = 0 then
    raise exception 'TRACKING_NO_FILES' using errcode = 'P0001';
  end if;
  perform _tracking_cleanup();

  insert into tracking_imports (file_name, storage_path, versions, summary)
  values (coalesce(p->>'fileName', ''), nullif(p->>'storagePath', ''), coalesce(p->'versions', '{}'),
          jsonb_build_object('warnings', coalesce(p->'warnings', '[]')))
  returning id into v_id;

  -- occurrence tính lại theo khoá của CSDL (vn_fold) và thứ tự dòng trong file (R3)
  insert into tracking_stage_debit_lines (import_id, company_id, round_no, ma_ncc, supplier_name, item_name, name_key, occurrence,
                                          doc_date, qty_period, qty_cum, amount_period, amount_cum, source_row)
  select v_id, c.id, x."round", btrim(x."maNcc"), coalesce(btrim(x."tenNcc"), ''),
         btrim(regexp_replace(x."itemName", '\s+', ' ', 'g')), vn_fold(x."itemName"),
         row_number() over (partition by c.id, x."round", btrim(x."maNcc"), vn_fold(x."itemName") order by x."sourceRow", e.ord),
         x."docDate"::date, coalesce(x."qtyPeriod", 0), coalesce(x."qtyCum", 0), coalesce(x."amountPeriod", 0),
         coalesce(x."amountCum", 0), x."sourceRow"
  from jsonb_array_elements(p->'debitLines') with ordinality e(j, ord)
  cross join lateral jsonb_to_record(e.j) as x(company text, "round" int, "maNcc" text, "tenNcc" text,
         "itemName" text, "docDate" text, "qtyPeriod" numeric, "qtyCum" numeric, "amountPeriod" numeric, "amountCum" numeric,
         "sourceRow" int)
  join companies c on c.code = x.company
  where coalesce(btrim(x."maNcc"), '') <> '' and coalesce(btrim(x."itemName"), '') <> '' and x."round" is not null;

  -- ngày lập hồ sơ trống giữ NULL ở dòng báo nợ; khi dựng lũy kế đầu kỳ mới lấy ngày lớn nhất của đợt (R4)

  insert into tracking_stage_supply_events (import_id, company_id, ma_ncc, supplier_name, seq_cum, round_no, seq_in_round,
                                            request_no, request_date, note, source_row)
  select v_id, c.id, btrim(x."maNcc"), coalesce(btrim(x."tenNcc"), ''), x."seqCum", x."round", x."seqInRound",
         coalesce(x."requestNo", ''), x."requestDate"::date, coalesce(x.note, ''), x."sourceRow"
  from jsonb_to_recordset(coalesce(p->'supplyEvents', '[]')) as x(company text, "maNcc" text, "tenNcc" text, "seqCum" int,
         "round" int, "seqInRound" int, "requestNo" text, "requestDate" text, note text, "sourceRow" int)
  join companies c on c.code = x.company
  where coalesce(btrim(x."maNcc"), '') <> '' and x."seqCum" is not null;

  insert into tracking_stage_ncc_info (import_id, ma_ncc, file, full_name, address, tax_code, representative, contract_no,
                                       contract_signed_date, note)
  select distinct on (btrim(x."maNcc")) v_id, btrim(x."maNcc"), coalesce(x.file, ''), x."fullName", x.address, x."taxCode",
         x.representative, x."contractNo", x."contractSignedDate"::date, x.note
  from jsonb_to_recordset(coalesce(p->'nccInfo', '[]')) as x("maNcc" text, file text, "fullName" text, address text,
         "taxCode" text, representative text, "contractNo" text, "contractSignedDate" text, note text)
  where coalesce(btrim(x."maNcc"), '') <> '';

  insert into tracking_stage_catalog (import_id, ma_ncc, alias_key, standard_name, unit, source_file)
  select distinct on (btrim(x."maNcc"), k.key) v_id, btrim(x."maNcc"), k.key, btrim(x."standardName"),
         coalesce(btrim(x.unit), ''), coalesce(x.file, '')
  from jsonb_to_recordset(coalesce(p->'catalog', '[]')) as x("maNcc" text, file text, "standardName" text, unit text, aliases jsonb)
  cross join lateral (
    select vn_fold(x."standardName") key, 0 pri
    union all select vn_fold(a), 1 from jsonb_array_elements_text(coalesce(x.aliases, '[]')) a
  ) k
  where coalesce(btrim(x."maNcc"), '') <> '' and k.key <> ''
  order by btrim(x."maNcc"), k.key, k.pri;

  perform _tracking_resolve(v_id);
  return _tracking_preview(v_id);
end $$;

-- p: [{maNcc, supplierId}] — lưu bảng ghép (nhớ cho các lần sau), trả bản xem trước tính lại
create or replace function public.tracking_map_suppliers(p_import bigint, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform _tracking_own_import(p_import);
  insert into tracking_supplier_map (ma_ncc, supplier_id)
  select btrim(x."maNcc"), x."supplierId" from jsonb_to_recordset(coalesce(p, '[]')) as x("maNcc" text, "supplierId" uuid)
  where coalesce(btrim(x."maNcc"), '') <> '' and x."supplierId" is not null
  on conflict (ma_ncc) do update set supplier_id = excluded.supplier_id, confirmed_by = auth.uid(), confirmed_at = now();
  perform _tracking_resolve(p_import);
  return _tracking_preview(p_import);
end $$;

-- p: [{maNcc, itemName, materialId}]
create or replace function public.tracking_map_materials(p_import bigint, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform _tracking_own_import(p_import);
  insert into tracking_material_map (ma_ncc, name_key, material_id)
  select distinct on (btrim(x."maNcc"), vn_fold(x."itemName")) btrim(x."maNcc"), vn_fold(x."itemName"), x."materialId"
  from jsonb_to_recordset(coalesce(p, '[]')) as x("maNcc" text, "itemName" text, "materialId" uuid)
  where coalesce(btrim(x."maNcc"), '') <> '' and vn_fold(x."itemName") <> '' and x."materialId" is not null
  on conflict (ma_ncc, name_key) do update set material_id = excluded.material_id, confirmed_by = auth.uid(), confirmed_at = now();
  perform _tracking_resolve(p_import);
  return _tracking_preview(p_import);
end $$;

create or replace function public.tracking_import_discard(p_import bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _tracking_own_import(p_import);
  update tracking_imports set status = 'discarded' where id = p_import;
  perform _tracking_clear_stage(p_import);
end $$;

-- Áp dụng bản xem trước vào bảng thật trong một transaction.
-- p: { nccInfo: [{ maNcc, fill: ["address","tax_code","contact_name","contract_no"], createContract }] }
-- Lỗi trong lúc ghi: bảng thật không đổi, lần nạp chuyển "failed", trả { ok: false, error }.
create or replace function public.tracking_import_apply(p_import bigint, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = public as $$
declare imp tracking_imports; pv jsonb; cos uuid[]; ev_cos uuid[]; v_err text; v_detail text; n_base int;
begin
  imp := _tracking_own_import(p_import);
  pv := _tracking_preview(p_import);
  if jsonb_array_length(pv->'blockingErrors') > 0 then
    raise exception 'TRACKING_DUPLICATE_EVENT' using errcode = 'P0001', detail = pv->'blockingErrors'->0->>'message';
  end if;
  select coalesce(array_agg(distinct company_id), '{}') into cos from tracking_stage_debit_lines where import_id = p_import;
  select case when imp.versions ? 'lan_cap'
              then coalesce(array_agg(distinct x), '{}') else '{}' end into ev_cos
  from (select unnest(cos) x union select company_id from tracking_stage_supply_events where import_id = p_import) u;

  begin
    -- 1. dòng báo nợ: thêm mới / cập nhật theo khoá; dòng không còn trong file của công ty có mặt → removed
    insert into tracking_debit_lines as t (company_id, round_no, ma_ncc, supplier_name, supplier_id, item_name, occurrence,
      material_id, unit, doc_date, qty_period, qty_cum, amount_period, amount_cum, state, first_import_id, last_import_id)
    select company_id, round_no, ma_ncc, supplier_name, supplier_id, item_name, occurrence, material_id, unit, doc_date,
           qty_period, qty_cum, amount_period, amount_cum, 'active', p_import, p_import
    from tracking_stage_debit_lines where import_id = p_import
    on conflict (company_id, round_no, ma_ncc, name_key, occurrence) do update
      set supplier_name = excluded.supplier_name, supplier_id = excluded.supplier_id, item_name = excluded.item_name,
          material_id = excluded.material_id, unit = excluded.unit, doc_date = excluded.doc_date,
          qty_period = excluded.qty_period, qty_cum = excluded.qty_cum, amount_period = excluded.amount_period,
          amount_cum = excluded.amount_cum, state = 'active', last_import_id = p_import;
    update tracking_debit_lines t set state = 'removed', last_import_id = p_import
    where t.state = 'active' and t.company_id = any(cos)
      and not exists (select 1 from tracking_stage_debit_lines s where s.import_id = p_import and s.company_id = t.company_id
                        and s.round_no = t.round_no and s.ma_ncc = t.ma_ncc and s.name_key = t.name_key
                        and s.occurrence = t.occurrence);

    -- 2. lần cấp
    insert into tracking_supply_events as t (company_id, ma_ncc, supplier_name, supplier_id, seq_cum, round_no, seq_in_round,
      request_no, request_date, note, needs_check, state, first_import_id, last_import_id)
    select company_id, ma_ncc, supplier_name, supplier_id, seq_cum, round_no, seq_in_round, request_no, request_date, note,
           needs_check, 'active', p_import, p_import
    from tracking_stage_supply_events where import_id = p_import
    on conflict (company_id, ma_ncc, seq_cum) do update
      set supplier_name = excluded.supplier_name, supplier_id = excluded.supplier_id, round_no = excluded.round_no,
          seq_in_round = excluded.seq_in_round, request_no = excluded.request_no, request_date = excluded.request_date,
          note = excluded.note, needs_check = excluded.needs_check, state = 'active', last_import_id = p_import;
    update tracking_supply_events t set state = 'removed', last_import_id = p_import
    where t.state = 'active' and t.company_id = any(ev_cos)
      and not exists (select 1 from tracking_stage_supply_events s where s.import_id = p_import and s.company_id = t.company_id
                        and s.ma_ncc = t.ma_ncc and s.seq_cum = t.seq_cum);

    -- 3. danh mục tên chuẩn của các NCC có file danh_muc trong lần nạp
    delete from tracking_catalog_aliases a
    where a.ma_ncc in (select ma_ncc from tracking_stage_catalog where import_id = p_import);
    insert into tracking_catalog_aliases (ma_ncc, alias_key, standard_name, unit, source_file)
    select ma_ncc, alias_key, standard_name, unit, source_file from tracking_stage_catalog where import_id = p_import;

    -- 4. dựng lại lũy kế đầu kỳ của các công ty có file (R4): mỗi (NCC, vật tư) lấy dòng đợt lớn nhất
    delete from material_baselines where company_id = any(cos);
    insert into material_baselines (company_id, supplier_code, supplier_id, supplier_name, material_id, name, unit, qty, amount,
                                    to_round, as_of, source)
    select distinct on (l.company_id, l.ma_ncc, l.name_key)
           l.company_id, l.ma_ncc, l.supplier_id, l.supplier_name, l.material_id, l.item_name, l.unit, l.qty_cum, l.amount_cum,
           l.round_no,
           coalesce(l.doc_date, (select max(d.doc_date) from tracking_debit_lines d where d.company_id = l.company_id
                                   and d.round_no = l.round_no and d.state = 'active')),
           'tracking #' || p_import
    from tracking_debit_lines l
    where l.state = 'active' and l.company_id = any(cos)
    order by l.company_id, l.ma_ncc, l.name_key, l.round_no desc, l.occurrence desc;
    get diagnostics n_base = row_count;

    -- 5. ncc_info: chỉ điền các trường đang trống mà người dùng đã chọn (FR-001d)
    update suppliers s set
      address = case when 'address' = any(f.fill) and btrim(s.address) = '' and n.address is not null then n.address else s.address end,
      tax_code = case when 'tax_code' = any(f.fill) and coalesce(btrim(s.tax_code), '') = '' and n.tax_code is not null
                      then n.tax_code else s.tax_code end,
      contact_name = case when 'contact_name' = any(f.fill) and btrim(s.contact_name) = '' and n.representative is not null
                          then n.representative else s.contact_name end,
      contract_no = case when 'contract_no' = any(f.fill) and btrim(s.contract_no) = '' and n.contract_no is not null
                         then n.contract_no else s.contract_no end
    from (select btrim(x."maNcc") ma_ncc, array(select jsonb_array_elements_text(coalesce(x.fill, '[]'))) fill
          from jsonb_to_recordset(coalesce(p->'nccInfo', '[]')) as x("maNcc" text, fill jsonb)) f
    join tracking_stage_ncc_info n on n.import_id = p_import and n.ma_ncc = f.ma_ncc
    cross join lateral (select g.id from _tracking_suggest_supplier(f.ma_ncc, '{}') g where g.how in ('map', 'code')) g
    where s.id = g.id and cardinality(f.fill) > 0;

    update tracking_imports
    set status = 'applied', applied_at = now(), applied_by = auth.uid(),
        summary = summary || jsonb_build_object('debitLines', pv->'debitLines', 'supplyEvents', pv->'supplyEvents',
                    'unmatchedSuppliers', jsonb_array_length(pv->'unmatchedSuppliers'),
                    'unmatchedMaterials', jsonb_array_length(pv->'unmatchedMaterials'), 'baselines', n_base,
                    'companies', (select coalesce(jsonb_agg(code order by code), '[]') from companies where id = any(cos)))
    where id = p_import;
    perform _tracking_clear_stage(p_import);
  exception when others then
    get stacked diagnostics v_err = message_text, v_detail = pg_exception_detail;
    update tracking_imports set status = 'failed', summary = summary || jsonb_build_object('error', v_err, 'detail', v_detail)
    where id = p_import;
    perform _tracking_clear_stage(p_import);
    return jsonb_build_object('ok', false, 'error', v_err, 'detail', v_detail);
  end;
  return jsonb_build_object('ok', true, 'summary', (select summary from tracking_imports where id = p_import));
end $$;

revoke execute on function public._tracking_suggest_supplier(text, text[]),
  public._tracking_resolve(bigint), public._tracking_preview(bigint), public._tracking_own_import(bigint),
  public._tracking_cleanup(), public._tracking_clear_stage(bigint) from public, anon, authenticated;
grant execute on function public.tracking_import_stage(jsonb), public.tracking_map_suppliers(bigint, jsonb),
  public.tracking_map_materials(bigint, jsonb), public.tracking_import_discard(bigint),
  public.tracking_import_apply(bigint, jsonb) to authenticated;

-- ---------- Storage: file gốc của từng lần nạp ----------
insert into storage.buckets (id, name, public, file_size_limit)
values ('tracking-imports', 'tracking-imports', false, 52428800)
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit;

drop policy if exists tracking_imports_obj_select on storage.objects;
create policy tracking_imports_obj_select on storage.objects for select to authenticated
  using (bucket_id = 'tracking-imports' and public.has_perm('tracking.import'));
drop policy if exists tracking_imports_obj_insert on storage.objects;
create policy tracking_imports_obj_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'tracking-imports' and public.has_perm('tracking.import')
              and (storage.foldername(name))[1] = auth.uid()::text);

-- ===== supabase/migrations/20261129000022_contract_tables.sql =====
-- Spec 002 / US2 — Hợp đồng NCC: hợp đồng nguyên tắc / mua bán / phụ lục, công ty áp dụng, dòng vật tư (không có đơn giá),
-- file scan, gắn đơn đặt hàng. Ghi chỉ qua hàm RPC. Chạy lại nhiều lần vẫn an toàn.

-- ---------- bảng ----------
create table if not exists public.supplier_contracts (
  id uuid primary key default gen_random_uuid(),
  contract_no text not null check (btrim(contract_no) <> ''),
  no_key text generated always as (public.vn_fold(contract_no)) stored,
  kind text not null default 'framework' check (kind in ('framework', 'sale', 'appendix')),
  parent_id uuid references public.supplier_contracts(id),
  supplier_id uuid not null references public.suppliers(id),
  signed_date date,
  valid_from date,
  valid_to date,
  note text not null default '',
  source text not null default 'manual' check (source in ('manual', 'ncc_info')),
  source_ref text not null default '',
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid() references auth.users(id),
  updated_at timestamptz not null default now(),
  updated_by uuid default auth.uid() references auth.users(id),
  cancelled_at timestamptz,
  cancelled_by uuid references auth.users(id),
  cancel_reason text not null default '',
  check (valid_to is null or valid_from is null or valid_to >= valid_from),
  check ((kind = 'appendix') = (parent_id is not null))
);
create unique index if not exists supplier_contracts_no on public.supplier_contracts (no_key);
create index if not exists supplier_contracts_supplier on public.supplier_contracts (supplier_id);
create index if not exists supplier_contracts_parent on public.supplier_contracts (parent_id);

create table if not exists public.supplier_contract_companies (
  contract_id uuid not null references public.supplier_contracts(id) on delete cascade,
  company_id uuid not null references public.companies(id),
  primary key (contract_id, company_id)
);

create table if not exists public.supplier_contract_lines (
  id uuid primary key default gen_random_uuid(),
  contract_id uuid not null references public.supplier_contracts(id) on delete cascade,
  line_no int not null default 1,
  material_id uuid not null references public.materials(id),
  unit text not null default '',
  qty numeric check (qty is null or qty > 0),
  note text not null default '',
  unique (contract_id, material_id)
);
create index if not exists supplier_contract_lines_material on public.supplier_contract_lines (material_id);

create table if not exists public.supplier_contract_files (
  id uuid primary key default gen_random_uuid(),
  contract_id uuid not null references public.supplier_contracts(id) on delete cascade,
  storage_path text not null unique,
  file_name text not null,
  mime text not null default '',
  size bigint not null default 0,
  uploaded_at timestamptz not null default now(),
  uploaded_by uuid default auth.uid() references auth.users(id),
  deleted_at timestamptz,
  deleted_by uuid references auth.users(id)
);
create index if not exists supplier_contract_files_contract on public.supplier_contract_files (contract_id) where deleted_at is null;

alter table public.purchase_orders add column if not exists contract_id uuid references public.supplier_contracts(id);
create index if not exists purchase_orders_contract on public.purchase_orders (contract_id);

-- ---------- kiểm tra ----------
-- phụ lục: hợp đồng gốc cùng NCC, không phải phụ lục
create or replace function public.check_supplier_contract() returns trigger
language plpgsql set search_path = public as $$
declare par supplier_contracts;
begin
  if new.kind = 'appendix' then
    select * into par from supplier_contracts where id = new.parent_id;
    if not found or par.kind = 'appendix' or par.supplier_id <> new.supplier_id or par.id = new.id then
      raise exception 'CONTRACT_APPENDIX_PARENT' using errcode = 'P0001';
    end if;
  end if;
  new.updated_at := now();
  new.updated_by := coalesce(auth.uid(), new.updated_by);
  return new;
end $$;
drop trigger if exists supplier_contracts_check on public.supplier_contracts;
create trigger supplier_contracts_check before insert or update on public.supplier_contracts
  for each row execute function public.check_supplier_contract();

-- đơn đặt hàng gắn hợp đồng: cùng NCC, hợp đồng không huỷ (chỉ kiểm tra khi đổi hợp đồng hoặc NCC)
create or replace function public.check_po_contract() returns trigger
language plpgsql set search_path = public as $$
declare c supplier_contracts;
begin
  if new.contract_id is null then return new; end if;
  if tg_op = 'UPDATE' and new.contract_id is not distinct from old.contract_id
     and new.supplier_id = old.supplier_id then
    return new;
  end if;
  select * into c from supplier_contracts where id = new.contract_id;
  if not found or c.supplier_id <> new.supplier_id or c.cancelled_at is not null then
    raise exception 'CONTRACT_SUPPLIER_MISMATCH' using errcode = 'P0001';
  end if;
  return new;
end $$;
drop trigger if exists purchase_orders_contract_check on public.purchase_orders;
create trigger purchase_orders_contract_check before insert or update on public.purchase_orders
  for each row execute function public.check_po_contract();

drop trigger if exists supplier_contracts_audit on public.supplier_contracts;
create trigger supplier_contracts_audit after insert or update or delete on public.supplier_contracts
  for each row execute function public.audit_row();
drop trigger if exists supplier_contract_lines_audit on public.supplier_contract_lines;
create trigger supplier_contract_lines_audit after insert or update or delete on public.supplier_contract_lines
  for each row execute function public.audit_row();
drop trigger if exists supplier_contract_files_audit on public.supplier_contract_files;
create trigger supplier_contract_files_audit after insert or update or delete on public.supplier_contract_files
  for each row execute function public.audit_row();

-- ---------- quyền đọc ----------
-- xem: có quyền contracts.view và (xem mọi công ty, hoặc hợp đồng áp dụng cho công ty mình, hoặc chưa gắn công ty nào)
create or replace function public.can_see_contract(p_id uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select has_perm('contracts.view') and (
    auth_sees_all()
    or exists (select 1 from supplier_contract_companies cc where cc.contract_id = p_id and cc.company_id = auth_company())
    or not exists (select 1 from supplier_contract_companies cc where cc.contract_id = p_id))
$$;

alter table public.supplier_contracts enable row level security;
alter table public.supplier_contract_companies enable row level security;
alter table public.supplier_contract_lines enable row level security;
alter table public.supplier_contract_files enable row level security;

drop policy if exists supplier_contracts_read on public.supplier_contracts;
create policy supplier_contracts_read on public.supplier_contracts for select to authenticated
  using (public.can_see_contract(id));
drop policy if exists supplier_contract_companies_read on public.supplier_contract_companies;
create policy supplier_contract_companies_read on public.supplier_contract_companies for select to authenticated
  using (public.can_see_contract(contract_id));
drop policy if exists supplier_contract_lines_read on public.supplier_contract_lines;
create policy supplier_contract_lines_read on public.supplier_contract_lines for select to authenticated
  using (public.can_see_contract(contract_id));
drop policy if exists supplier_contract_files_read on public.supplier_contract_files;
create policy supplier_contract_files_read on public.supplier_contract_files for select to authenticated
  using (deleted_at is null and public.can_see_contract(contract_id));
-- thêm file: quyền contracts.write; xoá: chỉ đánh dấu deleted_at qua hàm delete_contract_file
drop policy if exists supplier_contract_files_insert on public.supplier_contract_files;
create policy supplier_contract_files_insert on public.supplier_contract_files for insert to authenticated
  with check (public.has_perm('contracts.write') and deleted_at is null and public.can_see_contract(contract_id)
              and storage_path like contract_id::text || '/%');
grant select on public.supplier_contracts, public.supplier_contract_companies, public.supplier_contract_lines,
  public.supplier_contract_files to authenticated;
grant insert on public.supplier_contract_files to authenticated;

-- ---------- trạng thái (tính theo ngày, không lưu) ----------
create or replace view public.supplier_contracts_v with (security_invoker = true) as
select c.*,
  case when c.cancelled_at is not null then 'cancelled'
       when c.valid_from is not null and current_date < c.valid_from then 'not_started'
       when c.valid_to is not null and current_date > c.valid_to then 'expired'
       when c.valid_to is not null and c.valid_to - current_date <=
            coalesce((select (s.value #>> '{}')::int from public.app_settings s where s.key = 'contract_expiring_days'), 30)
         then 'expiring'
       else 'active' end as status,
  s.name as supplier_name,
  p.contract_no as parent_no
from public.supplier_contracts c
join public.suppliers s on s.id = c.supplier_id
left join public.supplier_contracts p on p.id = c.parent_id;
grant select on public.supplier_contracts_v to authenticated;

-- Khối lượng hợp đồng hiệu lực của (NCC, công ty, vật tư): tổng qty của hợp đồng gốc + phụ lục còn hiệu lực
-- (active/expiring, không huỷ) áp dụng cho công ty đó. Trả NULL khi không giới hạn (có dòng qty NULL),
-- 'none' (số 0 dòng) → trả -1 để phân biệt "không có trong hợp đồng".
create or replace function public.contract_qty(p_supplier uuid, p_company uuid, p_material uuid) returns numeric
language sql stable security definer set search_path = public as $$
  with l as (
    select cl.qty from supplier_contract_lines cl
    join supplier_contracts_v c on c.id = cl.contract_id
    where c.supplier_id = p_supplier and cl.material_id = p_material and c.status in ('active', 'expiring')
      and (exists (select 1 from supplier_contract_companies cc where cc.contract_id = c.id and cc.company_id = p_company)
           or not exists (select 1 from supplier_contract_companies cc where cc.contract_id = c.id))
  )
  select case when not exists (select 1 from l) then -1
              when exists (select 1 from l where qty is null) then null
              else (select sum(qty) from l) end
$$;

-- ---------- RPC ----------
-- p: {id, contract_no, kind, parent_id, supplier_id, signed_date, valid_from, valid_to, note,
--     company_ids:[uuid], lines:[{material_id, unit, qty, note}]}. Trả id hợp đồng.
create or replace function public.save_contract(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := nullif(p->>'id', '')::uuid;
  v_old supplier_contracts;
  v_no text := btrim(coalesce(p->>'contract_no', ''));
  v_kind text := coalesce(nullif(p->>'kind', ''), 'framework');
  v_parent uuid := nullif(p->>'parent_id', '')::uuid;
  v_supplier uuid := nullif(p->>'supplier_id', '')::uuid;
begin
  if not has_perm('contracts.write') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if v_no = '' or v_supplier is null or v_kind not in ('framework', 'sale', 'appendix') then
    raise exception 'VALIDATION' using errcode = 'P0001';
  end if;
  if v_kind <> 'appendix' then v_parent := null; end if;
  if v_kind = 'appendix' and v_parent is null then raise exception 'CONTRACT_APPENDIX_PARENT' using errcode = 'P0001'; end if;
  if nullif(p->>'valid_from', '') is not null and nullif(p->>'valid_to', '') is not null
     and (p->>'valid_to')::date < (p->>'valid_from')::date then
    raise exception 'VALIDATION' using errcode = 'P0001', detail = 'valid_to';
  end if;
  if exists (select 1 from supplier_contracts where no_key = vn_fold(v_no) and id is distinct from v_id) then
    raise exception 'CONTRACT_DUPLICATE_NO' using errcode = 'P0001';
  end if;

  if v_id is null then
    insert into supplier_contracts (contract_no, kind, parent_id, supplier_id, signed_date, valid_from, valid_to, note)
    values (v_no, v_kind, v_parent, v_supplier, nullif(p->>'signed_date', '')::date, nullif(p->>'valid_from', '')::date,
            nullif(p->>'valid_to', '')::date, coalesce(p->>'note', ''))
    returning id into v_id;
  else
    select * into v_old from supplier_contracts where id = v_id for update;
    if not found or not can_see_contract(v_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
    if v_old.cancelled_at is not null then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
    -- đổi NCC khi đã có đơn đặt hàng hoặc phụ lục gắn vào thì không cho
    if v_old.supplier_id <> v_supplier and (exists (select 1 from purchase_orders where contract_id = v_id)
                                            or exists (select 1 from supplier_contracts where parent_id = v_id)) then
      raise exception 'CONTRACT_SUPPLIER_MISMATCH' using errcode = 'P0001';
    end if;
    update supplier_contracts set contract_no = v_no, kind = v_kind, parent_id = v_parent, supplier_id = v_supplier,
      signed_date = nullif(p->>'signed_date', '')::date, valid_from = nullif(p->>'valid_from', '')::date,
      valid_to = nullif(p->>'valid_to', '')::date, note = coalesce(p->>'note', '')
    where id = v_id;
  end if;

  delete from supplier_contract_companies where contract_id = v_id;
  insert into supplier_contract_companies (contract_id, company_id)
  select distinct v_id, x::uuid from jsonb_array_elements_text(coalesce(p->'company_ids', '[]')) x where x <> '';

  -- dòng vật tư: thay toàn bộ theo danh sách gửi lên, giữ id dòng cũ khi trùng vật tư
  delete from supplier_contract_lines l where l.contract_id = v_id
    and l.material_id not in (select (x->>'material_id')::uuid from jsonb_array_elements(coalesce(p->'lines', '[]')) x
                              where nullif(x->>'material_id', '') is not null);
  insert into supplier_contract_lines as t (contract_id, line_no, material_id, unit, qty, note)
  select v_id, x.ord::int, (x.j->>'material_id')::uuid,
         coalesce(nullif(btrim(x.j->>'unit'), ''), (select m.unit from materials m where m.id = (x.j->>'material_id')::uuid), ''),
         nullif(x.j->>'qty', '')::numeric, coalesce(x.j->>'note', '')
  from jsonb_array_elements(coalesce(p->'lines', '[]')) with ordinality x(j, ord)
  where nullif(x.j->>'material_id', '') is not null
  on conflict (contract_id, material_id) do update
    set line_no = excluded.line_no, unit = excluded.unit, qty = excluded.qty, note = excluded.note;

  return v_id;
end $$;

create or replace function public.cancel_contract(p_id uuid, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not has_perm('contracts.write') or not can_see_contract(p_id) then
    raise exception 'NOT_ALLOWED' using errcode = '42501';
  end if;
  update supplier_contracts set cancelled_at = now(), cancelled_by = auth.uid(), cancel_reason = coalesce(btrim(p_reason), '')
  where id = p_id and cancelled_at is null;
  if not found then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
end $$;

create or replace function public.delete_contract_file(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare f supplier_contract_files;
begin
  select * into f from supplier_contract_files where id = p_id and deleted_at is null;
  if not found or not has_perm('contracts.write') or not can_see_contract(f.contract_id) then
    raise exception 'NOT_ALLOWED' using errcode = '42501';
  end if;
  update supplier_contract_files set deleted_at = now(), deleted_by = auth.uid() where id = p_id;
end $$;

-- gắn / bỏ gắn hợp đồng cho đơn đặt hàng (quyền ghi đơn của công ty đơn)
create or replace function public.link_po_contract(p_po uuid, p_contract uuid) returns void
language plpgsql security definer set search_path = public as $$
declare o purchase_orders;
begin
  select * into o from purchase_orders where id = p_po for update;
  if not found or not can_write_company(o.company_id, 'po') then
    raise exception 'NOT_ALLOWED' using errcode = '42501';
  end if;
  if p_contract is not null and not can_see_contract(p_contract) then
    raise exception 'CONTRACT_SUPPLIER_MISMATCH' using errcode = 'P0001';
  end if;
  update purchase_orders set contract_id = p_contract where id = p_po;
end $$;

revoke execute on function public.contract_qty(uuid, uuid, uuid) from anon;
grant execute on function public.save_contract(jsonb), public.cancel_contract(uuid, text),
  public.delete_contract_file(uuid), public.link_po_contract(uuid, uuid), public.contract_qty(uuid, uuid, uuid),
  public.can_see_contract(uuid) to authenticated;

-- ---------- Storage: file scan hợp đồng ----------
insert into storage.buckets (id, name, public, file_size_limit)
values ('contract-files', 'contract-files', false, 20971520)
on conflict (id) do update set public = false;

drop policy if exists contract_files_obj_select on storage.objects;
create policy contract_files_obj_select on storage.objects for select to authenticated
  using (bucket_id = 'contract-files'
         and exists (select 1 from public.supplier_contracts c where c.id::text = (storage.foldername(name))[1]));
drop policy if exists contract_files_obj_insert on storage.objects;
create policy contract_files_obj_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'contract-files' and public.has_perm('contracts.write')
              and exists (select 1 from public.supplier_contracts c where c.id::text = (storage.foldername(name))[1]));

-- ---------- Nạp tracking: tạo hợp đồng nguyên tắc từ ncc_info (research R9) ----------
-- p: { nccInfo: [{ maNcc, createContract: true }] }. Bỏ qua khi NCC chưa ghép, ncc_info không có số hợp đồng,
-- hoặc đã có hợp đồng cùng số. Công ty áp dụng = các công ty có dữ liệu tracking của NCC trong lần nạp.
create or replace function public._tracking_create_contracts(p_import bigint, p jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare r record; v_id uuid; n int := 0;
begin
  for r in
    select n.*, g.id supplier_id
    from jsonb_to_recordset(coalesce(p->'nccInfo', '[]')) as f("maNcc" text, "createContract" boolean)
    join tracking_stage_ncc_info n on n.import_id = p_import and n.ma_ncc = btrim(f."maNcc")
    cross join lateral (select g.id from _tracking_suggest_supplier(n.ma_ncc, '{}') g where g.how in ('map', 'code')) g
    where coalesce(f."createContract", false) and coalesce(btrim(n.contract_no), '') <> ''
      and not exists (select 1 from supplier_contracts c where c.no_key = vn_fold(n.contract_no))
  loop
    insert into supplier_contracts (contract_no, kind, supplier_id, signed_date, note, source, source_ref)
    values (btrim(r.contract_no), 'framework', r.supplier_id, r.contract_signed_date, coalesce(r.note, ''), 'ncc_info', r.file)
    returning id into v_id;
    insert into supplier_contract_companies (contract_id, company_id)
    select v_id, company_id from tracking_stage_debit_lines where import_id = p_import and ma_ncc = r.ma_ncc
    union select v_id, company_id from tracking_stage_supply_events where import_id = p_import and ma_ncc = r.ma_ncc;
    n := n + 1;
  end loop;
  return n;
end $$;
revoke execute on function public._tracking_create_contracts(bigint, jsonb) from public, anon, authenticated;

-- Gắn vào hàm đang chạy (giữ nguyên phần thân của đợt 15):
--  _tracking_preview: createContract = đề xuất số hợp đồng + ngày ký + đã có hay chưa;
--  tracking_import_apply: tạo hợp đồng ngay trước khi đánh dấu applied, ghi số hợp đồng đã tạo vào summary.
do $$
declare def text; new_def text;
begin
  def := pg_get_functiondef('public._tracking_preview(bigint)'::regprocedure);
  if position('_tracking_contract_hint' in def) = 0 then
    new_def := replace(def, '''createContract'', null',
      '''createContract'', /*_tracking_contract_hint*/ case when s.id is not null and coalesce(btrim(n.contract_no), '''') <> '''' then '
      || 'jsonb_build_object(''contractNo'', n.contract_no, ''signedDate'', n.contract_signed_date, '
      || '''exists'', exists (select 1 from supplier_contracts sc where sc.no_key = vn_fold(n.contract_no))) end');
    if new_def = def then raise exception 'không tìm thấy createContract trong _tracking_preview'; end if;
    execute new_def;
  end if;

  def := pg_get_functiondef('public.tracking_import_apply(bigint, jsonb)'::regprocedure);
  if position('_tracking_create_contracts' in def) = 0 then
    new_def := replace(def, '    update tracking_imports
    set status = ''applied''',
      '    n_contracts := _tracking_create_contracts(p_import, p);
    update tracking_imports
    set status = ''applied''');
    new_def := replace(new_def, '''baselines'', n_base,', '''baselines'', n_base, ''contracts'', n_contracts,');
    new_def := replace(new_def, 'n_base int;', 'n_base int; n_contracts int := 0;');
    if position('n_contracts int' in new_def) = 0 or position('_tracking_create_contracts(p_import, p)' in new_def) = 0
       or position('''contracts'', n_contracts' in new_def) = 0 then
      raise exception 'không gắn được bước tạo hợp đồng vào tracking_import_apply';
    end if;
    execute new_def;
  end if;
end $$;

-- ===== supabase/migrations/20261129000023_volume_dashboard.sql =====
-- Spec 002 / US3: dashboard khối lượng — NCC × công ty × vật tư: lũy kế đã cấp (tracking), giá trị báo nợ, đã đặt (ĐĐH),
-- khối lượng hợp đồng, còn lại / vượt. Lũy kế = cộng khối lượng/giá trị các đợt báo nợ còn hiệu lực (đến cuối kỳ nếu có
-- lọc kỳ), khớp tổng tracking; nhiều tên cùng ghép một vật tư thì cộng lại.
-- Chạy lại nhiều lần vẫn an toàn.

create index if not exists tracking_debit_lines_active on public.tracking_debit_lines (company_id, ma_ncc, name_key, round_no)
  where state = 'active';
create index if not exists purchase_order_lines_material on public.purchase_order_lines (material_id);

-- ngày hiệu lực của một dòng báo nợ: ngày chứng từ; trống thì lấy ngày lớn nhất của cùng NCC trong đợt, rồi của cả đợt
create or replace function public.tracking_line_date(p_company uuid, p_ma text, p_round int, p_date date) returns date
language sql stable security definer set search_path = public as $$
  select coalesce(p_date,
    (select max(d.doc_date) from tracking_debit_lines d
     where d.company_id = p_company and d.round_no = p_round and d.ma_ncc = p_ma and d.state = 'active'),
    (select max(d.doc_date) from tracking_debit_lines d
     where d.company_id = p_company and d.round_no = p_round and d.state = 'active'))
$$;

drop view if exists public.volume_summary_v;
drop function if exists public.volume_summary(date, date, uuid, uuid, uuid, uuid);
create or replace function public.volume_summary(
  p_from date default null, p_to date default null, p_supplier uuid default null, p_company uuid default null,
  p_material uuid default null, p_contract uuid default null)
returns table (
  company_id uuid, company_code text, supplier_id uuid, ma_ncc text, supplier_name text,
  material_id uuid, name_key text, item_name text, unit text,
  qty_supplied_cum numeric, amount_cum numeric, last_round int, last_doc_date date, qty_in_period numeric,
  qty_ordered numeric, qty_contract numeric, qty_remaining numeric, flag text)
language plpgsql stable security definer set search_path = public as $$
declare
  v_csup uuid; v_cmats uuid[];
begin
  if not has_perm('volume.view') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if p_contract is not null then
    if not can_see_contract(p_contract) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
    select c.supplier_id into v_csup from supplier_contracts c where c.id = p_contract;
    -- hợp đồng gốc kèm phụ lục của nó
    select array_agg(distinct l.material_id) into v_cmats from supplier_contract_lines l
    join supplier_contracts c on c.id = l.contract_id
    where c.id = p_contract or c.parent_id = p_contract;
  end if;

  return query
  with lines as (
    select l.*, tracking_line_date(l.company_id, l.ma_ncc, l.round_no, l.doc_date) eff
    from tracking_debit_lines l
    where l.state = 'active'
      and (auth_sees_all() or l.company_id = auth_company())
      and (p_company is null or l.company_id = p_company)
      and (p_supplier is null or l.supplier_id = p_supplier)
      and (p_material is null or l.material_id = p_material)
      and (p_contract is null or (l.supplier_id = v_csup and l.material_id = any(coalesce(v_cmats, '{}'))))
  ),
  -- lũy kế mỗi tên vật tư = cộng khối lượng/giá trị các đợt (đến cuối kỳ nếu lọc kỳ); không dùng cột lũy kế trong file
  -- vì có NCC ghi cột này không liên tục (đã thống nhất 29/11/2026)
  last as (
    select x.company_id, x.ma_ncc, x.name_key, x.supplier_id, max(x.supplier_name) supplier_name, x.material_id,
           min(x.item_name) item_name, max(x.unit) unit, sum(x.qty_period) qty_cum, sum(x.amount_period) amount_cum,
           max(x.round_no) round_no, max(x.eff) eff
    from lines x
    where p_to is null or x.eff <= p_to
    group by x.company_id, x.ma_ncc, x.name_key, x.supplier_id, x.material_id
  ),
  per as (
    select x.company_id, x.ma_ncc, x.name_key, sum(x.qty_period) q from lines x
    where (p_from is not null or p_to is not null) and x.eff >= coalesce(p_from, '-infinity'::date)
      and x.eff <= coalesce(p_to, 'infinity'::date)
    group by 1, 2, 3
  ),
  -- gộp các tên cùng ghép một vật tư (và các mã tracking cùng ghép một NCC); chưa ghép thì giữ riêng theo mã/tên
  sup as (
    select a.company_id, min(a.ma_ncc) ma_ncc, a.supplier_id, max(a.supplier_name) supplier_name,
           a.material_id, case when a.material_id is null then a.name_key end name_key,
           min(a.item_name) item_name, max(a.unit) unit,
           sum(a.qty_cum) qty_cum, sum(a.amount_cum) amount_cum, max(a.round_no) last_round, max(a.eff) last_doc_date,
           sum(coalesce(p.q, 0)) q_period
    from last a
    left join per p on p.company_id = a.company_id and p.ma_ncc = a.ma_ncc and p.name_key = a.name_key
    group by a.company_id, a.supplier_id, case when a.supplier_id is null then a.ma_ncc end,
             a.material_id, case when a.material_id is null then a.name_key end
  ),
  ord as (
    select o.company_id, o.supplier_id, ol.material_id, sum(ol.qty_ordered) q, min(ol.name) name, max(ol.unit) unit
    from purchase_order_lines ol
    join purchase_orders o on o.id = ol.po_id
    where o.status <> 'cancelled' and ol.material_id is not null
      and (auth_sees_all() or o.company_id = auth_company())
      and (p_company is null or o.company_id = p_company)
      and (p_supplier is null or o.supplier_id = p_supplier)
      and (p_material is null or ol.material_id = p_material)
      and (p_contract is null or (o.supplier_id = v_csup and ol.material_id = any(coalesce(v_cmats, '{}'))))
      and (p_from is null or o.order_date >= p_from)
      and (p_to is null or o.order_date <= p_to)
    group by 1, 2, 3
  ),
  j as (
    select coalesce(s.company_id, o.company_id) company_id, coalesce(s.supplier_id, o.supplier_id) supplier_id,
           s.ma_ncc, s.supplier_name, coalesce(s.material_id, o.material_id) material_id, s.name_key,
           coalesce(s.item_name, o.name) item_name, coalesce(nullif(s.unit, ''), o.unit, '') unit,
           coalesce(s.qty_cum, 0) qty_cum, coalesce(s.amount_cum, 0) amount_cum, s.last_round, s.last_doc_date,
           case when p_from is null and p_to is null then null else coalesce(s.q_period, 0) end q_period,
           coalesce(o.q, 0) q_ord
    from sup s
    full join ord o on o.company_id = s.company_id and o.supplier_id = s.supplier_id and o.material_id = s.material_id
  ),
  k as (
    select j.*, case when j.supplier_id is null or j.material_id is null then -1
                     else contract_qty(j.supplier_id, j.company_id, j.material_id) end cq
    from j
  )
  select k.company_id, c.code, k.supplier_id, coalesce(k.ma_ncc, s.code), coalesce(s.name, k.supplier_name),
         k.material_id, k.name_key, coalesce(m.name, k.item_name), k.unit,
         k.qty_cum, k.amount_cum, k.last_round, k.last_doc_date, k.q_period, k.q_ord,
         case when k.cq = -1 then null else k.cq end,
         case when k.cq is null or k.cq = -1 then null else k.cq - k.qty_cum end,
         case when k.cq = -1 then 'outside_contract'
              when k.cq is null then 'unlimited'
              when k.qty_cum > k.cq then 'over'
              else 'ok' end
  from k
  join companies c on c.id = k.company_id
  left join suppliers s on s.id = k.supplier_id
  left join materials m on m.id = k.material_id
  order by coalesce(s.name, k.supplier_name), coalesce(m.name, k.item_name), c.code;
end $$;

revoke execute on function public.volume_summary(date, date, uuid, uuid, uuid, uuid) from public, anon;
grant execute on function public.volume_summary(date, date, uuid, uuid, uuid, uuid), public.tracking_line_date(uuid, text, int, date)
  to authenticated;

-- toàn bộ (không lọc kỳ); lọc theo quyền như hàm
create or replace view public.volume_summary_v with (security_invoker = true) as
select * from public.volume_summary();
grant select on public.volume_summary_v to authenticated;

-- ===== supabase/migrations/20261129000024_notifications_v2.sql =====
-- Spec 002 / US4: thông báo trong app — tiêu đề, nội dung, đường dẫn, chống trùng; người dùng tự tắt từng loại;
-- người nhận theo quyền + phạm vi công ty; hợp đồng sắp hết hạn; vượt/ngoài hợp đồng khi nạp tracking.
-- Chạy lại nhiều lần vẫn an toàn.

-- ---------- bảng ----------
alter table public.notifications add column if not exists title text not null default '';
alter table public.notifications add column if not exists body text not null default '';
alter table public.notifications add column if not exists link text;
alter table public.notifications add column if not exists ref_table text;
alter table public.notifications add column if not exists ref_id text;
alter table public.notifications add column if not exists dedupe_key text;
create unique index if not exists notifications_dedupe on public.notifications (user_id, dedupe_key) where dedupe_key is not null;
create index if not exists notifications_user_recent on public.notifications (user_id, created_at desc);

create table if not exists public.notification_prefs (
  user_id uuid not null references auth.users(id) on delete cascade,
  kind text not null check (kind in ('pending_approval', 'returned', 'over_contract', 'outside_contract',
                                     'contract_expiring', 'tracking_import')),
  enabled boolean not null default true,
  updated_at timestamptz not null default now(),
  primary key (user_id, kind)
);

-- lần gần nhất mỗi người kiểm tra hợp đồng sắp hết hạn (giới hạn 1 lần/giờ)
create table if not exists public.notification_checks (
  user_id uuid primary key references auth.users(id) on delete cascade,
  expiry_checked_at timestamptz not null default now()
);

alter table public.notification_prefs enable row level security;
alter table public.notification_checks enable row level security;
drop policy if exists notification_prefs_own on public.notification_prefs;
create policy notification_prefs_own on public.notification_prefs for select to authenticated using (user_id = auth.uid());
-- notification_checks: chỉ hàm security definer đọc/ghi

-- ---------- quyền của một người bất kỳ (không phải người đang đăng nhập) ----------
create or replace function public.user_has_perm(u uuid, p text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from profiles pr
    where pr.id = u and pr.is_active
      and ('admin' = any(pr.roles)
           or exists (select 1 from app_roles r where r.code = any(pr.roles) and p = any(r.permissions))))
$$;

-- người u xem được công ty c (c null = không giới hạn công ty)
create or replace function public.user_sees_company(u uuid, c uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select c is null
      or user_has_perm(u, 'scope.all_companies')
      or exists (select 1 from profiles p join units un on un.id = p.unit_id
                 where p.id = u and p.is_active and (un.sees_all_companies or un.company_id = c))
$$;

create or replace function public.notification_enabled(u uuid, k text) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select enabled from notification_prefs where user_id = u and kind = k), true)
$$;

-- Người nhận theo loại (data-model §4). p_company: công ty của dòng; p_contract: hợp đồng (sắp hết hạn).
create or replace function public.notification_recipients(p_kind text, p_company uuid default null,
                                                          p_supplier uuid default null, p_contract uuid default null)
returns setof uuid language sql stable security definer set search_path = public as $$
  select p.id from profiles p
  where p.is_active and notification_enabled(p.id, p_kind)
    and case p_kind
      when 'over_contract' then user_has_perm(p.id, 'volume.view') and user_sees_company(p.id, p_company)
      when 'outside_contract' then user_has_perm(p.id, 'volume.view') and user_sees_company(p.id, p_company)
      when 'contract_expiring' then user_has_perm(p.id, 'contracts.view')
        and (not exists (select 1 from supplier_contract_companies cc where cc.contract_id = p_contract)
             or exists (select 1 from supplier_contract_companies cc
                        where cc.contract_id = p_contract and user_sees_company(p.id, cc.company_id)))
      when 'tracking_import' then user_has_perm(p.id, 'tracking.import')
      else false
    end
$$;

-- Ghi thông báo cho danh sách người nhận; trùng dedupe_key thì bỏ qua. Trả số thông báo mới.
create or replace function public._notify(p_users uuid[], p_kind text, p_title text, p_body text, p_link text,
                                          p_ref_table text default null, p_ref_id text default null,
                                          p_dedupe text default null) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  insert into notifications (user_id, kind, title, body, link, ref_table, ref_id, dedupe_key)
  select distinct u, p_kind, coalesce(p_title, ''), coalesce(p_body, ''), p_link, p_ref_table, p_ref_id, p_dedupe
  from unnest(p_users) u
  where u is not null and notification_enabled(u, p_kind)
  on conflict (user_id, dedupe_key) where dedupe_key is not null do nothing;
  get diagnostics n = row_count;
  return n;
end $$;

-- Thông báo về phiếu (chờ duyệt, bị trả lại) do các hàm cũ ghi chỉ có user_id/request_id/kind:
-- tự điền tiêu đề + đường dẫn, và bỏ qua nếu người nhận đã tắt loại này.
create or replace function public.notifications_fill() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_no text;
begin
  if not notification_enabled(new.user_id, new.kind) then return null; end if;
  if new.request_id is not null and coalesce(new.title, '') = '' then
    select request_no into v_no from requests where id = new.request_id;
    new.title := case new.kind
      when 'pending_approval' then 'Chờ duyệt: phiếu ' || coalesce(v_no, '')
      when 'returned' then 'Phiếu ' || coalesce(v_no, '') || ' bị trả lại'
      else coalesce(v_no, '') end;
    new.link := coalesce(new.link, '/phieu/' || new.request_id);
    new.ref_table := coalesce(new.ref_table, 'requests');
    new.ref_id := coalesce(new.ref_id, new.request_id::text);
  end if;
  return new;
end $$;
drop trigger if exists notifications_fill on public.notifications;
create trigger notifications_fill before insert on public.notifications
  for each row execute function public.notifications_fill();

-- Hợp đồng sắp hết hạn: gọi khi tải trang; chỉ cho người đang đăng nhập, tối đa 1 lần/giờ. Trả số thông báo mới.
create or replace function public.ensure_expiry_notifications() returns int
language plpgsql security definer set search_path = public as $$
declare u uuid := auth.uid(); n int := 0; r record;
begin
  if u is null or not user_has_perm(u, 'contracts.view') then return 0; end if;
  if exists (select 1 from notification_checks where user_id = u and expiry_checked_at > now() - interval '1 hour') then
    return 0;
  end if;
  insert into notification_checks (user_id, expiry_checked_at) values (u, now())
  on conflict (user_id) do update set expiry_checked_at = now();
  for r in
    select c.id, c.contract_no, c.valid_to, c.supplier_name from supplier_contracts_v c
    where c.status = 'expiring' and u in (select notification_recipients('contract_expiring', null, c.supplier_id, c.id))
  loop
    n := n + _notify(array[u], 'contract_expiring', 'Hợp đồng ' || r.contract_no || ' sắp hết hạn',
                     r.supplier_name || ' — hết hạn ngày ' || to_char(r.valid_to, 'DD/MM/YYYY'),
                     '/hop-dong/' || r.id, 'supplier_contracts', r.id::text,
                     'expiring:' || r.id || ':' || r.valid_to);
  end loop;
  return n;
end $$;

-- Sau khi nạp tracking: vượt / ngoài hợp đồng cho các NCC trong lần nạp, và báo đã nạp.
create or replace function public._tracking_notify(p_import bigint) returns int
language plpgsql security definer set search_path = public as $$
declare r record; n int := 0; v_by uuid;
begin
  for r in
    with k as (
      select l.company_id, l.supplier_id, l.material_id, sum(l.qty_period) qty, max(l.round_no) last_round
      from tracking_debit_lines l
      where l.state = 'active' and l.material_id is not null and l.supplier_id is not null
        and l.ma_ncc in (select distinct ma_ncc from tracking_stage_debit_lines where import_id = p_import)
      group by 1, 2, 3
    )
    select k.*, contract_qty(k.supplier_id, k.company_id, k.material_id) cq,
           m.name mat_name, m.unit, s.name sup_name, co.code co_code
    from k join materials m on m.id = k.material_id join suppliers s on s.id = k.supplier_id
    join companies co on co.id = k.company_id
  loop
    if r.cq = -1 then
      n := n + _notify(array(select notification_recipients('outside_contract', r.company_id, r.supplier_id)),
        'outside_contract', 'Ngoài hợp đồng: ' || r.mat_name,
        r.sup_name || ' — ' || r.co_code || ': đã cấp ' || trim_scale(r.qty) || ' ' || r.unit || ', chưa có trong hợp đồng',
        '/khoi-luong/' || r.supplier_id || '/' || r.material_id, 'materials', r.material_id::text,
        'outside:' || r.company_id || ':' || r.supplier_id || ':' || r.material_id);
    elsif r.cq is not null and r.qty > r.cq then
      n := n + _notify(array(select notification_recipients('over_contract', r.company_id, r.supplier_id)),
        'over_contract', 'Vượt khối lượng hợp đồng: ' || r.mat_name,
        r.sup_name || ' — ' || r.co_code || ': lũy kế ' || trim_scale(r.qty) || ' / hợp đồng ' || trim_scale(r.cq) || ' ' || r.unit,
        '/khoi-luong/' || r.supplier_id || '/' || r.material_id, 'materials', r.material_id::text,
        'over:' || r.company_id || ':' || r.supplier_id || ':' || r.material_id || ':' || r.last_round);
    end if;
  end loop;

  select coalesce(applied_by, created_by) into v_by from tracking_imports where id = p_import;
  n := n + _notify(array(select notification_recipients('tracking_import')) || v_by, 'tracking_import',
    'Đã nạp tracking lần #' || p_import, coalesce((select file_name from tracking_imports where id = p_import), ''),
    '/quan-tri/nap-tracking', 'tracking_imports', p_import::text, 'import:' || p_import);
  return n;
end $$;

-- ---------- RPC cho giao diện ----------
create or replace function public.mark_notifications_read(p_ids bigint[] default null) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if auth.uid() is null then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  update notifications set read_at = now()
  where user_id = auth.uid() and read_at is null and (p_ids is null or id = any(p_ids));
  get diagnostics n = row_count;
  return n;
end $$;

create or replace function public.set_notification_pref(p_kind text, p_enabled boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  insert into notification_prefs (user_id, kind, enabled) values (auth.uid(), p_kind, coalesce(p_enabled, true))
  on conflict (user_id, kind) do update set enabled = excluded.enabled, updated_at = now();
end $$;

-- Nối vào tracking_import_apply (sau bước tạo hợp đồng của update-16)
do $$
declare def text; new_def text;
begin
  def := pg_get_functiondef('public.tracking_import_apply(bigint, jsonb)'::regprocedure);
  if position('_tracking_notify' in def) = 0 then
    new_def := replace(def, '    update tracking_imports
    set status = ''applied''',
      '    perform _tracking_notify(p_import);
    update tracking_imports
    set status = ''applied''');
    if new_def = def then raise exception 'không gắn được bước thông báo vào tracking_import_apply'; end if;
    execute new_def;
  end if;
end $$;

revoke execute on function public._notify(uuid[], text, text, text, text, text, text, text),
  public._tracking_notify(bigint), public.notification_recipients(text, uuid, uuid, uuid),
  public.user_has_perm(uuid, text), public.user_sees_company(uuid, uuid), public.notification_enabled(uuid, text)
  from public, anon, authenticated;
revoke execute on function public.ensure_expiry_notifications(), public.mark_notifications_read(bigint[]),
  public.set_notification_pref(text, boolean) from public, anon;
grant execute on function public.ensure_expiry_notifications(), public.mark_notifications_read(bigint[]),
  public.set_notification_pref(text, boolean) to authenticated;
grant select on public.notification_prefs to authenticated;

-- ===== supabase/migrations/20261129000025_self_host.sql =====
-- Spec 003 — tự host trên Postgres thường + PostgREST: đăng nhập trong app, lưu file trên đĩa NAS.
-- Cần chạy sau supabase/bootstrap.sql (schema auth/storage). Chạy lại nhiều lần vẫn an toàn.

-- ===== Đăng nhập =====
create table if not exists auth.login_failures (
  id bigserial primary key,
  email text not null,
  at timestamptz not null default now()
);
create index if not exists login_failures_email_at on auth.login_failures (email, at);

-- Trả về tài khoản khi email + mật khẩu đúng; sai thì trả rỗng (không raise để lượt sai được ghi lại).
-- Quá 10 lần sai trong 15 phút: tạm khoá email đó.
create or replace function public.app_login(p_email text, p_password text)
returns table (id uuid, email text, status text)
language plpgsql security definer set search_path = public, extensions, auth as $$
declare
  e text := lower(trim(coalesce(p_email, '')));
  u auth.users;
  active boolean;
begin
  if e = '' or coalesce(p_password, '') = '' then
    return query select null::uuid, null::text, 'INVALID'::text; return;
  end if;
  delete from auth.login_failures f where f.at < now() - interval '1 day';
  if (select count(*) from auth.login_failures f where f.email = e and f.at > now() - interval '15 minutes') >= 10 then
    return query select null::uuid, null::text, 'LOCKED'::text; return;
  end if;
  select * into u from auth.users x where lower(x.email) = e;
  if u.id is null or u.encrypted_password is null
     or u.encrypted_password <> extensions.crypt(p_password, u.encrypted_password) then
    insert into auth.login_failures (email) values (e);
    return query select null::uuid, null::text, 'INVALID'::text; return;
  end if;
  select p.is_active into active from profiles p where p.id = u.id;
  if (u.banned_until is not null and u.banned_until > now()) or not coalesce(active, false) then
    return query select null::uuid, null::text, 'DISABLED'::text; return;
  end if;
  delete from auth.login_failures f where f.email = e;
  update auth.users x set last_sign_in_at = now() where x.id = u.id;
  return query select u.id, u.email::text, 'OK'::text;
end $$;

-- ===== Lưu file =====
-- Ghi siêu dữ liệu file với quyền của người dùng (security invoker) để áp chính sách RLS storage.objects.
create or replace function public.storage_object_put(p_bucket text, p_name text, p_size bigint, p_mime text)
returns uuid
language plpgsql security invoker set search_path = public, storage as $$
declare
  b storage.buckets;
  new_id uuid;
begin
  if auth.uid() is null then raise exception 'NOT_ALLOWED'; end if;
  if p_name is null or p_name = '' or p_name like '/%' or p_name like '%\\%'
     or p_name ~ '(^|/)\.\.?(/|$)' or length(p_name) > 500 then
    raise exception 'INVALID_PATH';
  end if;
  select * into b from storage.buckets where id = p_bucket;
  if b.id is null then raise exception 'BUCKET_NOT_FOUND'; end if;
  if b.file_size_limit is not null and coalesce(p_size, 0) > b.file_size_limit then
    raise exception 'FILE_TOO_LARGE';
  end if;
  if exists (select 1 from storage.objects o where o.bucket_id = p_bucket and o.name = p_name) then
    raise exception 'DUPLICATE';
  end if;
  insert into storage.objects (bucket_id, name, owner, metadata)
  values (p_bucket, p_name, auth.uid(), jsonb_build_object('size', p_size, 'mimetype', p_mime))
  returning storage.objects.id into new_id;
  return new_id;
end $$;

-- Người dùng có được đọc file này không (RLS select trên storage.objects quyết định)
create or replace function public.storage_object_readable(p_bucket text, p_name text)
returns boolean
language sql stable security invoker set search_path = public, storage as $$
  select exists (select 1 from storage.objects o where o.bucket_id = p_bucket and o.name = p_name)
$$;

-- Bỏ siêu dữ liệu khi ghi file lên đĩa thất bại (chỉ chính người vừa tạo, trong 10 phút)
create or replace function public.storage_object_abort(p_bucket text, p_name text)
returns void
language sql security definer set search_path = public, storage as $$
  delete from storage.objects o
  where o.bucket_id = p_bucket and o.name = p_name and o.owner = auth.uid()
    and o.created_at > now() - interval '10 minutes'
$$;

-- ===== Quyền gọi hàm =====
-- Trên Postgres thường, hàm tạo ra mặc định ai cũng gọi được (PUBLIC, kể cả anon). Với các hàm còn quyền
-- mặc định đó: cấp rõ cho authenticated/service_role rồi thu lại từ PUBLIC. Hàm đã cố ý chặn (revoke) giữ nguyên.
do $$
declare f record;
begin
  for f in
    select p.oid::regprocedure as sig
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and (p.proacl is null
           or exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0 and a.privilege_type = 'EXECUTE'))
  loop
    execute format('grant execute on function %s to authenticated, service_role', f.sig);
    execute format('revoke execute on function %s from public', f.sig);
  end loop;
end $$;
revoke execute on all functions in schema public from anon;
revoke execute on function public.app_login(text, text) from authenticated;
grant execute on function public.app_login(text, text) to anon, service_role;
grant usage, select on all sequences in schema public to authenticated, service_role;
grant select, insert, update, delete on all tables in schema public to authenticated, service_role;

-- PostgREST đọc lại cấu trúc sau khi migration chạy
notify pgrst, 'reload schema';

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

-- ===== supabase/deploy/update-06-vat-tu.sql =====
-- Cập nhật đợt 6 (2026-11-28): danh mục vật tư theo nhà cung cấp. Dán vào Supabase SQL Editor và bấm Run. Chạy lại nhiều lần vẫn an toàn.

-- Danh mục vật tư theo nhà cung cấp: một vật tư có thể do nhiều NCC cấp, mỗi NCC có giá và ghi chú riêng.

alter table public.materials add column if not exists aliases text[] not null default '{}';
alter table public.materials add column if not exists note text;
-- tên vật tư không trùng (không phân biệt hoa thường, khoảng trắng thừa) để nhập lại không bị nhân đôi
create unique index if not exists materials_name_key
  on public.materials (lower(regexp_replace(btrim(name), '\s+', ' ', 'g')));

create table if not exists public.supplier_materials (
  id uuid primary key default gen_random_uuid(),
  supplier_id uuid not null references public.suppliers(id) on delete cascade,
  material_id uuid not null references public.materials(id) on delete cascade,
  unit_price numeric check (unit_price is null or unit_price >= 0), -- đơn giá chưa VAT
  vat_rate numeric check (vat_rate is null or (vat_rate >= 0 and vat_rate < 100)), -- phần trăm
  note text,
  created_at timestamptz not null default now(),
  unique (supplier_id, material_id)
);
create index if not exists supplier_materials_material on public.supplier_materials (material_id);

alter table public.supplier_materials enable row level security;
drop policy if exists supplier_materials_read on public.supplier_materials;
create policy supplier_materials_read on public.supplier_materials for select to authenticated using (true);
drop policy if exists supplier_materials_admin on public.supplier_materials;
create policy supplier_materials_admin on public.supplier_materials for all to authenticated
  using (public.has_role('admin')) with check (public.has_role('admin'));

-- Nhập danh mục vật tư theo NCC (Nhà máy Nhiệt điện Long Phú 1, xuất ngày 2026-11-28). Chạy lại nhiều lần vẫn an toàn.
begin;
insert into public.suppliers (code, name) values
('AnNam','Công ty TNHH Đầu tư Thương mại Dịch vụ An Nam'),
('AnThinh','Công ty TNHH Vật liệu Xây dựng và Xây dựng An Thịnh'),
('ChauThoi','Công ty Cổ phần Bê tông 620 Châu Thới'),
('CongHieu','Công ty TNHH Thương mại và Sản xuất Cơ khí Công Hiếu'),
('DangLe','Công ty TNHH Xây dựng Đăng Lê'),
('DatViet','Công ty TNHH Đạt Việt Plywood'),
('DuongHoang','Công ty TNHH Thương mại Kỹ thuật Dương Hoàng'),
('Ecotherms','Công ty cổ phần Ecotherms'),
('GPS','Công ty TNHH GPS Việt Nam'),
('GPSVN','Công ty TNHH GPS Việt Nam'),
('HaThanh','Công ty Cổ phần Bê tông Hà Thanh'),
('HoaiThanh','Công ty TNHH MTV Vật liệu Xây dựng và Xây dựng Hoài Thanh'),
('HungAnh','Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh'),
('LinhPhuong','Công ty TNHH MTV TM DV Linh Phượng'),
('NganNam','Công ty TNHH Xây dựng Sản xuất Thương mại Dịch vụ Phát triển Ngàn Năm'),
('NgocGiau','Công ty TNHH Điện máy Xây dựng Ngọc Giàu'),
('NgocThanhNam','Công ty TNHH SX TM DV Ngọc Thành Nam'),
('NhanLuat','Công ty cổ phần thép Nhân Luật Miền Nam'),
('NhatTien','Công ty cổ phần thép Nhật Tiến'),
('PhuocViet','Công ty TNHH Đầu tư phát triển Phước Việt'),
('Proco','Công ty Cổ phần Tư vấn Xây dựng và Thương mại Proco'),
('QuangTung','CÔNG TY TNHH XD TM DV QUANG TÙNG'),
('SieuViet','CÔNG TY TNHH MÁY XÂY DỰNG TỰ ĐỘNG SIÊU VIỆT'),
('SonKhangNguyen','Công ty TNHH Đầu tư Xây dựng và Thương mại Khang Nguyễn'),
('SonPhucChau','Công ty TNHH Thương mại và Xây lắp Phúc Châu'),
('Song Hop Luc','Công ty TNHH Lưới thép hàn Song Hợp Lực'),
('SongThin','Công ty TNHH Thương mại Song Thìn'),
('TamHoaPhat','Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát'),
('TamHoaThepGiaCong','Doanh nghiệp tư nhân Tám Hoa'),
('TanHiep','Công ty TNHH Thương mại Vật liệu Xây dựng Tân Hiệp'),
('TanPhat','Công ty TNHH Thiết bị điện và Vật tư Tấn Phát'),
('TienAnh','Công ty TNHH Thương mại Dịch vụ Sản xuất - Xây dựng Tiến Anh'),
('TruongThinh','Công ty Cổ phần Xây dựng Trường Thịnh'),
('TueLam','Công ty TNHH Thương mại Xây dựng Tuệ Lâm'),
('VinaSteel','Công ty TNHH TM DV VinaSteel')
on conflict (code) do update set name = excluded.name;
insert into public.materials (name, unit, code, aliases) values
('Giầy bảo hộ lao động BH08-2','Đôi',null,'{}'::text[]),
('Mũ BHLĐ Thủy Dương N20','Cái',null,'{}'::text[]),
('Áo phản quang','Cái',null,'{}'::text[]),
('Kính BHLĐ EV105 trắng','Cái',null,'{}'::text[]),
('Mũ BHLĐ (SENDA VN L2)','Cái',null,'{}'::text[]),
('Giày bảo hộ lao động','Đôi',null,'{}'::text[]),
('Kính BHLĐ Y2221','Cái',null,'{}'::text[]),
('Dây cẩu bạt 3T6M','Sợi',null,'{}'::text[]),
('Dây cẩu bạt 3 tấn x 4 mét','Sợi',null,'{}'::text[]),
('Dây cẩu bạt 3T3M','Sợi',null,'{}'::text[]),
('Dây cẩu bạt 3T5M','Sợi',null,'{}'::text[]),
('Dây phản quang 5cm','Cuộn',null,'{}'::text[]),
('Màng cuộn nilon PE','Kg',null,array['Màng nilon PE']::text[]),
('Dây đai nâng hạ hàng hóa loại 5T dài 6m','Chiếc',null,'{}'::text[]),
('Găng tay tráng phủ cao su','Đôi',null,'{}'::text[]),
('Ủng BHLĐ','Đôi',null,'{}'::text[]),
('Dây toàn thân Kukje màu nâu K051-33','Cái',null,'{}'::text[]),
('Dây chống sốc 2 móc nhôm Kukje tĩnh điện màu đỏ','Cái',null,'{}'::text[]),
('Bình chữa cháy bột ABC Dophin DPA-ABC4','Bình',null,'{}'::text[]),
('Que hàn Kim Tín KT-6013 E6013-3.2mm','Kg',null,'{}'::text[]),
('Que hàn Kim Tín KT-6013 E6013-4.0mm','Kg',null,'{}'::text[]),
('Đinh vít sàn gỗ răng thưa','Kg',null,'{}'::text[]),
('Đinh CNST45','Hộp',null,array['Đinh CN ST45']::text[]),
('Đá cắt 107.1,2.16 xanh','Viên',null,'{}'::text[]),
('POLISHING ACCESSORY - Dĩa Xoàn KC vàng rãnh HP 100 ( ACT - Thép Không Gỉ ) Mới 100%.','Cái',null,'{}'::text[]),
('Lưỡi cưa gỗ 110x20mm T30 - 2608644315','Cái',null,'{}'::text[]),
('Gạch bê tông viên 80x55x35mm ( Con kê bê tông NLSG 75W)','Viên',null,'{}'::text[]),
('Gạch bê tông viên 45x55x26mm (Con kê bê tông NLSG 35/40/45/50)','Viên',null,'{}'::text[]),
('Que hàn KOBE LB5218 - 4.0','Kg',null,'{}'::text[]),
('Màng công trình phú phát 4m','Cuộn',null,'{}'::text[]),
('Găng tay hàn','Đôi',null,'{}'::text[]),
('Gạch bê tông viên 65x50x33mm (Con kê bê tông NLSG 45/55/60)','Viên',null,'{}'::text[]),
('Đèn pin','Cái',null,'{}'::text[]),
('Que hàn sắt Kim Tín KT421 D2.5 20kg/thùng','Kg',null,'{}'::text[]),
('Bao PP','Cái',null,'{}'::text[]),
('Cát vàng','m³',null,'{}'::text[]),
('Đá 0x4','m³',null,'{}'::text[]),
('Đá mi','m³',null,'{}'::text[]),
('Thép phi 10','cây',null,'{}'::text[]),
('Xi măng','Bao',null,'{}'::text[]),
('Đá 1x2','m³',null,'{}'::text[]),
('Kẽm buộc','Kg',null,'{}'::text[]),
('Thép mạ nhôm kẽm','Kg',null,array['Tôn phẳng 4 ly (1200x7000)','Tôn phẳng khổ 1,2m dày 0,4mm']::text[]),
('Thép phi 6','Kg',null,'{}'::text[]),
('Thép phi 8','Kg',null,'{}'::text[]),
('Cọc vuông BTCT 35x35 (cm)','md',null,array['Sản xuất, vận chuyển cọc vuông BTCT 35x35 (cm), gồm 2 đoạn theo BVTK được Chủ đầu tư phê duyệt do bên A cung cấp (không bao gồm cẩu hạ cọc)']::text[]),
('Mối nối cọc 35x35 (cm): 4x(250x250x12)mm','mối nối',null,array['Mối nối cọc 35x35cm: 4x(250x250x12)mm','Mối nối cọc 35x35 (cm)']::text[]),
('Bịt sóng đầu dương','Cái',null,array['Bịt đầu sóng dương']::text[]),
('Gạch block 20 - KT: 19 x 19 x 39cm','Viên',null,'{}'::text[]),
('Gạch thẻ - KT: 4 x 8 x 18cm','Viên',null,'{}'::text[]),
('Gạch ống KT: 8 x 8 x 18cm','Viên',null,'{}'::text[]),
('Gạch block 10 - KT: 19 x 10 x 39cm','Viên',null,'{}'::text[]),
('Ván ép phủ phim 1220 x 2440 x 18mm','Tấm',null,'{}'::text[]),
('Ván ép phủ phim 1220 x 2440 x 12mm','Tấm',null,'{}'::text[]),
('Ván ép phủ phim 1220 x 2440 x 15mm','Tấm',null,array['Ván phủ phim 1220 x 2440 x 15mm']::text[]),
('Đèn pha 200W, model EST-TGD7070-200W 220V 6500K, hiệu EST, mới 100%','Cái',null,array['Đèn pha 200W, model DSYTGD7070-200W 220V, hiệu DSY, mới 100%']::text[]),
('Đầu cos bít SC10','Cái',null,'{}'::text[]),
('Cầu chì tép (10cái/hộp)','Hộp',null,'{}'::text[]),
('Cầu chì sứ (20cái/hộp)','Hộp',null,'{}'::text[]),
('Đầu cos bít SC25','Cái',null,'{}'::text[]),
('CVV1.5X3L - Cáp điện Lion - CVV 3x1.5 - 300/500V','Mét',null,array['Cáp điện Lion - CVV 3x1.5 - 300/500V']::text[]),
('CVV4.0X3L - Cáp điện Lion - CVV 3x4 - 300/500V','Mét',null,'{}'::text[]),
('CVV10X4L - Dây, cáp điện CVV 4x10 - 0.6/1kV','Mét',null,array['CXV10X4L - Cáp điện Lion - CXV 4x10 - 0.6/1kV']::text[]),
('F013-6ECO - Phích cắm di động PCE 16A 3P 230V, 6H, IP44','Cái',null,'{}'::text[]),
('F213-6ECO - ổ cắm nối PCE 16A 3P 230V 6H IP44','Cái',null,'{}'::text[]),
('ABN104C4P100 - áp tô mát (cầu dao điện tự động) ABN 104C 100A','Cái',null,'{}'::text[]),
('ABN204C4P150 - Áp tô mát (cầu dao điện tự động) ABN 204C 150A','Cái',null,'{}'::text[]),
('32GRHS30A - Cầu dao tự ngắt khi rò dòng và quá tải 32GRhS 30mA 30A','Cái',null,'{}'::text[]),
('ME-43 - CTĐT 3 pha 1 giá 3x5(100)A, 3x220/380V-3x230/400V, CCX1','Cái',null,'{}'::text[]),
('4621X1.2 - Tủ 400x600x210x1.2','Cái',null,'{}'::text[]),
('TFP30/40 - ống gân xoắn OSPEN 30/40','Mét',null,'{}'::text[]),
('Dây cáp điện CVV 2.5 mm² x 3C','Mét',null,'{}'::text[]),
('32GRHS30A - Cầu dao tự ngắt khi rò dòng và quá tải 32GRhS 30A','Cái',null,'{}'::text[]),
('ABN104C4P100 - Cầu dao điện tự động ABN 104C 100A','Cái',null,'{}'::text[]),
('ABN204C4P150 - Cầu dao điện ABN 204C 150A','Cái',null,'{}'::text[]),
('4625X1.2 - Tủ 400x600x250x1.2','Cái',null,'{}'::text[]),
('MPN2-113 - Ổ cắm công nghiệp gắn nổi 2P+E 16A IP44','Cái',null,'{}'::text[]),
('MPN2-013 - Phích cắm công nghiệp 2P+E 16A IP44','Cái',null,'{}'::text[]),
('Đèn pha 200W, model EST-TGD5054-200W 220V 6500K, hiệu EST, mới 100%','Cái',null,'{}'::text[]),
('Mũi khoan tháp','Cái',null,'{}'::text[]),
('Đế + cầu chì','Bộ',null,'{}'::text[]),
('Đèn báo pha','Cái',null,'{}'::text[]),
('Đầu cos bít SC16','Cái',null,'{}'::text[]),
('Đèn báo phi 22 220V','Cái',null,'{}'::text[]),
('EBN53C30A - Cầu dao tự ngắt khi rò dòng và quá tải EBN 53c 30mA 30A','Cái',null,'{}'::text[]),
('MPN2-124 - ổ cắm công nghiệp gắn nổi 3P+E 32A IP44','Cái',null,'{}'::text[]),
('6830X1.2 - Tủ 600x800x300x1.2','Cái',null,'{}'::text[]),
('Cầu đấu nối điện: HYT-1003','Cái',null,'{}'::text[]),
('Phích cắm công nghiệp 3 chấu 16A TYPE-013','Cái',null,'{}'::text[]),
('Ổ cắm di động công nghiệp 3 chấu 16A TYPE-213','Cái',null,'{}'::text[]),
('Ổ cắm nổi công nghiệp 3 chấu 16A TYPE-113','Cái',null,'{}'::text[]),
('TFP65/85 - Ống gân xoắn OSPEN 65/85','Mét',null,'{}'::text[]),
('Dây cáp vặn xoắn ABC 50mm² x 4C','Mét',null,'{}'::text[]),
('L50 - Nối cáp 50 mm²','Cái',null,'{}'::text[]),
('Dây cáp điện CV/LF 2.5 mm²','Mét',null,'{}'::text[]),
('Dây cáp điện CV/LF 1.5 mm²','Mét',null,'{}'::text[]),
('Tấm cách nhiệt ECO XPS Foam TT36Kg/m3 (600x1200x50)mm','Tấm',null,array['Tấm cách nhiệt ECO XPS Foam TT36Kg/m3 (600x1200x50)mm màu xanh lá - Trơn']::text[]),
('GPS Filter 25mm','Tấm',null,'{}'::text[]),
('GPS Filter 20mm','Tấm',null,'{}'::text[]),
('GPS Filter 30mm','Tấm',null,'{}'::text[]),
('GPS Membrane','Kg',null,'{}'::text[]),
('GPS Linestop 2010','m',null,'{}'::text[]),
('GPS Grout M60','Kg',null,array['GPS Grout M60 (Vữa rót không co ngót gốc xi măng mác 60)']::text[]),
('GPS Sealant 889','Tuýp',null,'{}'::text[]),
('Súng bắn keo','Cái',null,'{}'::text[]),
('GPS Waterstop V250','m',null,'{}'::text[]),
('GPS SP 58','Lít',null,'{}'::text[]),
('Vận chuyển','Chuyến',null,array['cước vận chuyển từ Hà Nội đến Cần Thơ']::text[]),
('Erostick 3mm cát','m²',null,'{}'::text[]),
('GPS Filler 2.5cm','Tấm',null,'{}'::text[]),
('Dao hàn băng cản nước','Cái',null,array['Dao hàn băng cản nước (Bộ)']::text[]),
('Bê tông C10R28 độ sụt 12±2','m³',null,'{}'::text[]),
('Bê tông C21R27 độ sụt 12±2','m³',null,'{}'::text[]),
('Bê tông C21R28 độ sụt 12±2','m³',null,'{}'::text[]),
('Bê tông C28R28 độ sụt 12±2','m³',null,'{}'::text[]),
('Bê tông C35R28 độ sụt 12±2','m³',null,'{}'::text[]),
('Bê tông M150R28 độ sụt 12±2','m³',null,'{}'::text[]),
('Bê tông M150R28 độ sụt 14±2','m³',null,'{}'::text[]),
('Bê tông lạnh C35R28 độ sụt 12±2','m³',null,array['Bê tông lạnh C35R28 độ sụt 12±3']::text[]),
('Bù vận chuyển','Chuyến',null,array['Phụ thu vận chuyển dưới 5m3','Dịch vụ vận chuyển BTTP','Dịch vụ vận chuyển BTTP (dưới 5m3)']::text[]),
('Bơm bê tông cần (cột, dầm)','m³',null,array['Bơm cần (Vách, dưới 42m)','Bơm cần (Tường, dưới 42m)']::text[]),
('Bơm bê tông cần (cột, dầm) (tính theo ca)','ca',null,'{}'::text[]),
('Bơm bê tông cần (sàn, móng)','m³',null,array['Bơm bê tông cần (Đổ sàn, móng)','Bơm cần (Sàn, dưới 42m)','Bơm cần (Móng, dưới 42m) (m³)']::text[]),
('Bơm bê tông cần (sàn, móng) (tính theo ca)','ca',null,'{}'::text[]),
('Bơm ngang (cột, đường ống 100m)','ca',null,'{}'::text[]),
('Bơm ngang (cột, đường ống 55m)','m³',null,'{}'::text[]),
('Bơm ngang (cột, đường ống 80m)','ca',null,'{}'::text[]),
('Bơm ngang (cột, đường ống 85m)','m³',null,'{}'::text[]),
('Bơm ngang (móng, đường ống 70m)','ca',null,'{}'::text[]),
('Bơm ngang (nền, đường ống 0 - 50m)','m³',null,'{}'::text[]),
('Bơm ngang (nền, đường ống 0 - 50m) (tính theo ca)','ca',null,'{}'::text[]),
('Bơm ngang (nền, đường ống 75m)','m³',null,'{}'::text[]),
('Bơm ngang (nền, đường ống 85m)','m³',null,'{}'::text[]),
('Chuyển chân bơm','lần',null,array['Phụ thu chuyển chân bơm','Bơm cần (Di chuyển chân bơm)']::text[]),
('Hoãn ca bơm','ca',null,'{}'::text[]),
('Rời ca bơm','ca',null,'{}'::text[]),
('Xe bồn chở nước','Chuyến',null,'{}'::text[]),
('Bê tông C28R7 độ sụt 12±2','m³',null,'{}'::text[]),
('Bơm bê tông cần (cột, dầm) (trên 42m) (tính theo ca)','ca',null,array['Bơm cần (Vách, trên 42m)','Bơm cần (Mương, trên 42m)']::text[]),
('Bơm ngang (hố ga, đường ống 70m) (tính theo ca)','ca',null,'{}'::text[]),
('Bơm ngang (hố ga, đường ống 81m) (tính theo ca)','ca',null,'{}'::text[]),
('Bơm ngang (mương, đường ống 50m)','m³',null,'{}'::text[]),
('Bơm ngang (mương, đường ống 60m)','m³',null,'{}'::text[]),
('Bơm ngang (nền, đường ống 45m) (tính theo ca)','ca',null,'{}'::text[]),
('Bơm ngang (nền, đường ống 50m) (tính theo ca)','ca',null,'{}'::text[]),
('Bơm ngang (nền, đường ống 70m) (tính theo ca)','ca',null,'{}'::text[]),
('Bơm ngang (nền, đường ống 91m)','m³',null,'{}'::text[]),
('Bơm ngang (sàn, đường ống 50m) (tính theo ca)','ca',null,'{}'::text[]),
('Bơm ngang (sàn, đường ống 60m)','m³',null,'{}'::text[]),
('Bơm ngang (sàn, đường ống 60m) (tính theo ca)','ca',null,'{}'::text[]),
('Bơm ngang (sàn, đường ống 70m)','m³',null,'{}'::text[]),
('Bơm ngang (sàn, đường ống 85m)','m³',null,'{}'::text[]),
('Vữa M75','m³',null,array['BTTP Vữa M75','Bê tông thương phẩm vữa M75']::text[]),
('Bơm bê tông cần (sàn, móng) (trên 42m) (tính theo ca)','ca',null,array['Bơm cần (Móng, trên 42m) (ca)']::text[]),
('Phụ thu ca bơm chờ','ca',null,array['Dịch vụ bơm chờ']::text[]),
('Bơm ngang (sàn cao 19.5m, đường ống 50m)','m³',null,array['Bơm ngang (Sàn cao 19.5m, 50m ống)','Bơm ngang (Bơm tĩnh)- Sàn cao 19.5m - 50m']::text[]),
('Bơm ngang (sàn cao 19.5m, đường ống 70m)','m³',null,array['Bơm ngang (Sàn cao 19.5m, 70m ống)','Bơm ngang (Bơm tĩnh)- Sàn cao 19.5m - 70m']::text[]),
('Thép D12','cây',null,'{}'::text[]),
('Thép D6','Kg',null,'{}'::text[]),
('Thép D8','Kg',null,'{}'::text[]),
('Ống PVC-U hệ mét(ISO) DN 200 x 7.7mm PN8 - 4m','Mét',null,'{}'::text[]),
('Ống PVC-U hệ mét(ISO) DN 160 x 6.2mm PN8 - 4m','Mét',null,'{}'::text[]),
('Ống PVC-U hệ mét(ISO) DN 110 x 4.2mm PN8 - 4m','Mét',null,'{}'::text[]),
('Ống PVC-U hệ mét(ISO) DN 60 x 2.3mm PN8 - 4m','Mét',null,'{}'::text[]),
('Keo dán PVC-U 1000gr(có chổi)','Hộp',null,'{}'::text[]),
('Nối thẳng phun PVC-U DN 200 PN10','Cái',null,'{}'::text[]),
('Nối góc 45độ phun PVC-U ISO DN 160 PN8','Cái',null,'{}'::text[]),
('Nối góc 45độ phun PVC-U ISO DN 110 PN10','Cái',null,'{}'::text[]),
('Ống PVC-U hệ mét(ISO) DN 200 x 3.9mm PN4 - 4m','Mét',null,'{}'::text[]),
('Nối góc 90độ phun PVC-U ISO DN 160 PN10','Cái',null,'{}'::text[]),
('Ống PVC-U hệ mét(ISO) DN 200 x 4.9mm PN5 - 4m','Mét',null,'{}'::text[]),
('Ống PVC-U hệ mét(ISO) DN 27 x 1.6mm PN12.5 - 4m','Mét',null,'{}'::text[]),
('Ống PVC-U hệ mét(ISO) DN 75 x 1.9mm PN5 - 4m','Mét',null,'{}'::text[]),
('Ống PVC-U hệ mét(ISO) DN 160 x 3.2mm PN4 - 4m','Mét',null,'{}'::text[]),
('Nối thẳng phun PVC-U ISO DN 160 PN6','Cái',null,'{}'::text[]),
('Nối góc 90độ phun PVC-U ISO DN 110 PN10','Cái',null,'{}'::text[]),
('Nối thẳng phun PVC-U ISO DN 200 PN6','Cái',null,'{}'::text[]),
('Đầu bịt phun PVC-U ISO DN 110 PN6','Cái',null,'{}'::text[]),
('Ống PVC-U hệ mét(ISO) DN 110 x 2.7mm PN5 - 4m','Mét',null,'{}'::text[]),
('Nối góc 45độ phun PVC-U ISO DN 110 PN6','Cái',null,'{}'::text[]),
('Đầu bịt phun PVC-U ISO DN 160 PN6','Cái',null,'{}'::text[]),
('Nối góc 45độ phun PVC-U ISO DN 160 PN6','Cái',null,'{}'::text[]),
('Đầu bịt phun PVC-U ISO DN 200 PN6','Cái',null,'{}'::text[]),
('Nối góc 45độ phun PVC-U ISO DN 200 PN6','Cái',null,'{}'::text[]),
('Ống PVC-U hệ mét(ISO) DN 21 x 1.2mm PN10 - 4m','Mét',null,'{}'::text[]),
('Gạch block - KT: 19 x 19 x 39cm','Viên',null,'{}'::text[]),
('Gạch block - KT: 10 x 19 x 39cm','Viên',null,'{}'::text[]),
('Ống CPVC SCH40: DN150_6','Mét',null,'{}'::text[]),
('Nối thẳng CPVC SCH800 DN150_ 6"','Cái',null,'{}'::text[]),
('Keo 724 CEMENT (946ML/QT)','Lon',null,'{}'::text[]),
('Keo hoạt động bề mặt ống nhựa PVC/CPVC Bailey P1050 màu tím 946ml','Lon',null,array['Ống CPVC SCH40: DN150_6 (lon, 408.000đ)']::text[]),
('Cước vận chuyển hàng giao công trình HĐ thay thế','Chuyến',null,'{}'::text[]),
('Thiết bị đo độ đường thẳng trên tường bằng tia laser dùng trong xây dựng, Model: TYK12LS','Cái',null,'{}'::text[]),
('Máy cắt sắt(355MM) Makita - M2403B','Cái',null,'{}'::text[]),
('Máy đục bê tông cầm tay BT8079A','Cái',null,'{}'::text[]),
('Máy thổi bụi (khí) cầm tay hoạt động bằng pin hiệu DEKTON; Model: M21-TL600M, màu xanh','Cái',null,'{}'::text[]),
('Máy đục bê tông hiệu BTEC BT0810A','Cái',null,'{}'::text[]),
('Máy mài góc(100mm). Model: GA4030','Cái',null,'{}'::text[]),
('Motor dùi rung BT ZN70 - 1,5kw/220V điện','Cái',null,'{}'::text[]),
('Bơm ly tâm, loại đặt chìm dưới nước, cửa hút: 4 inch, công suất: 2.2 kW, model: WQD45-7-1.1S, hiệu: FUKIYAMA, hoạt động bằng điện 220V 50Hz, mới 100%','Cái',null,'{}'::text[]),
('Máy hàn que dùng điện ZX7-300 E','Cái',null,'{}'::text[]),
('Máy đầm cóc loại cầm tay, hiệu: Fuki, model: HCD100, lực đầm: 20kN, gồm động cơ điện 220V 50Hz','Cái',null,'{}'::text[]),
('Động cơ nổ chạy bằng xăng( đốt trong kiểu Piston) nhãn hiệu: SHIRUKU, ký hiệu: GX200, công suất: 6.5HP','Cái',null,'{}'::text[]),
('Máy xịt rửa áp lực cao BT391','Cái',null,array['Máy xịt rửa áp lực cao BT3918']::text[]),
('Động cơ điện 1 pha. Hiệu Hoàng Anh, model HA1.1kw -1450v/p','Cái',null,'{}'::text[]),
('Máy mài góc(100mm/840w/ công tắc trượt). Model:9556HN','Cái',null,'{}'::text[]),
('Bơm nước Super 1.5hp','Cái',null,'{}'::text[]),
('Máy hàn MMA200I','Cái',null,'{}'::text[]),
('Máy hàn hồ quang kim loại MMA415CL','Cái',null,'{}'::text[]),
('Máy khoan búa cầm tay không chổi than hoạt động bằng Pin ( không kèm Pin và sạc) mod: 5213, điện áp 21V, hiệu Drama, Mới 100%','Chiếc',null,'{}'::text[]),
('Máy cưa đĩa(185mm) Makita 5806B','Cái',null,'{}'::text[]),
('Máy cắt sắt GCO230 - 0601B560K0','Cái',null,'{}'::text[]),
('Máy cắt sắt(355mm) Makita M2401B','Cái',null,'{}'::text[]),
('Động cơ nổ chạy bằng xăng( đốt trong kiểu Piston) nhãn hiệu: SHIRUKU, ký hiệu: GX200, công suất:6.5HP','Cái',null,'{}'::text[]),
('Máy mài cầm tay 1086A','Cái',null,'{}'::text[]),
('Máy đục bê tông cầm tay CLA8010','Cái',null,'{}'::text[]),
('Máy bơm nước SPW 1100- A16, 220V-1100W','Cái',null,'{}'::text[]),
('CÂY HÀN HASOON 25','cây',null,'{}'::text[]),
('Máy cưa gỗ cầm tay 7013','Cái',null,'{}'::text[]),
('Dây bơm bùn 5m, phụ kiện của máy bơm bùn, hiệu:Fuki','dây',null,'{}'::text[]),
('Máy cưa gỗ 6185','Cái',null,'{}'::text[]),
('Đá cắt Meifeng DC 355GC','Cái',null,'{}'::text[]),
('Lưỡi cưa gỗ MEIFENG 180*60T (2024CQ-24004)','Cái',null,'{}'::text[]),
('Máy khoan đa năng(26mm) Makita HR2670X5','Cái',null,'{}'::text[]),
('Bơm đặt chìm dưới nước, hiệu: FUKIYAMA, model: 2DK-20, điện 220V-50Hz, công suất: 3 HP','Cái',null,'{}'::text[]),
('Máy khoan cầm tay hoạt động bằng pin, hiệu DEKTON, model M21-RH2603XPRO, màu olive','Cái',null,'{}'::text[]),
('Máy khoan 13li Bosch GSB550-06011A15K0','Cái',null,'{}'::text[]),
('Máy mài góc GWS 7-100T','Cái',null,'{}'::text[]),
('Máy đục bê tông cầm tay 8268G','Cái',null,'{}'::text[]),
('Máy bơm nước cao áp Hồng Ký Super 1.5HP HKP-D-19-25-1.1','Cái',null,'{}'::text[]),
('Máy cắt kim loại đặt cố định hiệu Dekton, Model: DK-255B','Cái',null,'{}'::text[]),
('Thước gạt dài 2m, phụ kiện của máy đầm thước cầm tay, bằng thép','Cái',null,'{}'::text[]),
('Dây đầm rung 45mm x 6m, phụ kiện của máy đầm rung loại cầm tay, hiệu: Fuki','Cái',null,array['Dây đầm rung 45mm x 6m, phụ kiện của máy đầm rung loại cầm tay, hiệu: Fuki, mới 100%']::text[]),
('Máy Nổ ZH1133 ND','Máy',null,'{}'::text[]),
('Thước gạt dài 3m, phụ kiện của máy đầm thước cầm tay, bằng thép','Cái',null,'{}'::text[]),
('Máy cưa gỗ cầm tay Fico FC-185A','Cái',null,'{}'::text[]),
('Máy bơm nước ly tâm đặt chìm dưới nước, Nhãn hiệu: HAITUN. Ký hiệu: QDX10-15-1.1. Công suất 1.1KW-220V','Cái',null,'{}'::text[]),
('Máy khoan động lực GSB 600','Cái',null,'{}'::text[]),
('Dây đầm rung 60mm x 6m, dây của máy đầm, hiệu Fuki','Sợi',null,'{}'::text[]),
('Máy cắt sắt loại để bàn hoạt động bằng động cơ điện BT357A','Cái',null,'{}'::text[]),
('Dây bơm bùn 5m, phụ kiện của máy bơm bùn, hiệu: Fuki','Cái',null,'{}'::text[]),
('Mốp xốp cách nhiệt','m³',null,'{}'::text[]),
('Thép dây mạ kẽm 3.0mm','Kg',null,'{}'::text[]),
('Thép mạ kẽm','Kg',null,'{}'::text[]),
('Máy khoan đá loại cố định hiệu DCA AZZ250 cs 3800W','Cái',null,'{}'::text[]),
('Mũi khoan ống - Hiệu TPC - Kích thước: 108x350mm','Mũi',null,'{}'::text[]),
('Mũi khoan ống hiệu TPC 168x350mm','Mũi',null,'{}'::text[]),
('Mũi khoan ống hiệu TPC 220x350mm','Mũi',null,'{}'::text[]),
('Mũi khoan ống hiệu TPC 245x350mm','Mũi',null,'{}'::text[]),
('Máy đầm cóc loại cầm tay, hiệu: Fuki, model: RM80, công suất: 7.5HP, gồm động cơ xăng, hàng mới 100%','Cái',null,'{}'::text[]),
('Xe rùa XR.N065.020.BH76358020.06','Chiếc',null,'{}'::text[]),
('Xe rùa XR.N063.020.BH76358020.06','Chiếc',null,'{}'::text[]),
('Xe rùa XR.N063.020.BH76358020.02','Chiếc',null,'{}'::text[]),
('Đá cắt T41-180x2x22 WA46 PBF inox xanh','Viên',null,'{}'::text[]),
('Đá cắt T41-125x1.2x22 WA46 PBF inox xanh','Viên',null,array['Đá cắt T41-125x1.2x22WA46 PBF inox xanh']::text[]),
('Đá cắt T41-107x1.2x16 WA 46 RBF inox xanh','Viên',null,'{}'::text[]),
('Đá mài T27-125x6x22 A24 QBF xanh','Viên',null,'{}'::text[]),
('Chất kết dính đi từ Silicone Apollo acrylic A100','Chai',null,'{}'::text[]),
('Chất bịt kín, bọt nở Apollo Foam - Straw','Chai',null,'{}'::text[]),
('Máy bơm nước SPW 1500- A19, 220V-1500W','Cái',null,'{}'::text[]),
('Máy mài góc(100MM/540W/Công tắc đuôi) Makita-M0910B','Cái',null,'{}'::text[]),
('MÁY BƠM TJSW 1100','Cái',null,'{}'::text[]),
('Dây bơm nước của máy bơm nước áp lực cao, chất liệu: PVC, 8.5mm x 15m, hiệu: FUKIYAMA, mới 100%','Sợi',null,'{}'::text[]),
('Bơm đặt chìm dưới nước, hiệu: FUKIYAMA, model: 2DK-20, điện 220V-50Hz, công suất: 3 HP, mới 100%','Cái',null,'{}'::text[]),
('Dây đầm rung 60mm x 6m, dây của máy đầm, hiệu Fuki, mới 100%','Sợi',null,'{}'::text[]),
('Dây bơm bùn 5m, phụ kiện của máy bơm bùn, hiệu: Fuki, mới 100%','Cái',null,'{}'::text[]),
('Thước gạt dài 3m, phụ kiện của máy đầm thước cầm tay, bằng thép, hàng mới 100%','Cái',null,'{}'::text[]),
('Ống dẫn hơi bằng nhựa PVC và sợi cotton hiệu BGA BGA8.5WG5','Cái',null,'{}'::text[]),
('Ống cao su lưu hóa đã được gia cố với vật liệu dệt, có kèm phụ kiện ghép nối loại phi 50mm, dài 5,7m -5,9m','Cái',null,'{}'::text[]),
('Ống cao su lưu hóa đã được gia cố với vật liệu dệt,có kèm phụ kiện ghép nối loại phi 50mm, dài 3,7m-3,9m','Cái',null,'{}'::text[]),
('Lưỡi cắt 255x25x40T','Cái',null,'{}'::text[]),
('Vít Tole sắt 25 50Kg','Kg',null,'{}'::text[]),
('Vít Tole sắt 50 20Kg','Kg',null,'{}'::text[]),
('Sửa chữa đầm bàn SHIRUKU: Thay nhớt + bình xăng con','Cái',null,'{}'::text[]),
('Sửa chữa đầm bàn SHIRUKU: Làm hơi + Pittong + thay nhớt','Cái',null,'{}'::text[]),
('Sửa chữa đầm bàn SHIRUKU: Thay dây coro + thay nhớt','Cái',null,'{}'::text[]),
('Sửa chữa máy xăng SHIRUKU: Thay chụp gió + chụp dựt','Cái',null,'{}'::text[]),
('Sửa chữa đầm cóc FUKI: Thay nhớt + làm hơi pittong','Cái',null,'{}'::text[]),
('Sửa chữa quấn motor bơm chìm rác thải SPW','Cái',null,'{}'::text[]),
('Sửa chữa thay đạn đầu bơm FUKI (6 lần)','Cái',null,'{}'::text[]),
('Sửa chữa thay bộ đầm cóc PRO','Cái',null,'{}'::text[]),
('Bộ KIT Bơm Dầu Điện CH8020DC 12V/24V 40L/P Tự Động- 24V 40L/P Cò tự động','Cái',null,'{}'::text[]),
('Thùng vuông 1000L','Cái',null,'{}'::text[]),
('Mũi khoan bê tông đường kính lớn 180x350mm, hiệu DongCheng','Cái',null,'{}'::text[]),
('Găng tay BHLĐ ngắn 1 lớp','Đôi',null,'{}'::text[]),
('Đá cắt T41-355x3x25.4WA 30 PBF inox xanh','Viên',null,'{}'::text[]),
('Mặt nạ hàn đội đầu','Cái',null,'{}'::text[]),
('Máy mài cầm tay 1002A','Cái',null,'{}'::text[]),
('Cọ lăn Việt Mỹ 21 cm','cây',null,'{}'::text[]),
('Màng công trình PE','Kg',null,'{}'::text[]),
('Dầu nhờn Ramax Extra 20W50 SL 1L Quart (1thùng 20 bình)','Lít',null,'{}'::text[]),
('Dây bơm bùn 6m, phụ kiện của máy bơm bùn, hiệu: Fuki, mới 100%','Cái',null,'{}'::text[]),
('Máy uốn thép có bánh xe di chuyển hiệu TV kí hiệu GF25 , đủ phụ kiện','Cái',null,'{}'::text[]),
('Thiết bị đo độ đường thẳng trên tường bằng tia laser dùng trong xây dựng, Model: TYK5LP , hiệu TOYOKO','Cái',null,'{}'::text[]),
('Tời điện treo, model:LES-S230, (dạng hệ tời bánh răng đơn giản), sức tải 230kg, TSKT 220V/1300W, 1 pha 50/60Hz, hiệu Super Fuki','Máy',null,'{}'::text[]),
('BỘ DỤNG CỤ TOLSEN 15141 24 MÓN','Bộ',null,'{}'::text[]),
('Dây đầm rung 35mm x 4m, phụ kiện của máy đầm rung loại cầm tay, hiệu: Fuki, mới 100%','Cái',null,'{}'::text[]),
('Ống ruột gà âm tường Ø 25 (HDPE)','Cuộn',null,'{}'::text[]),
('Bồn đứng thấp 2000 lít màu xanh dương (New)','Cái',null,'{}'::text[]),
('Lưới xây tô 1x3m','Cuộn',null,'{}'::text[]),
('Đinh thép 5P','Kg',null,'{}'::text[]),
('Giàn giáo','Bộ',null,'{}'::text[]),
('Tôn xốp PU dày 0.5','m',null,'{}'::text[]),
('Đinh Vít Tôn Sắt 12#X1"','Kg',null,'{}'::text[]),
('Vít đã ren bằng thép có vòng đệm VT50( 4.8mm*50mm)','Kg',null,'{}'::text[]),
('Thép dây mạ kẽm 3.5mm','Kg',null,'{}'::text[]),
('Máy mài cầm tay hoạt động bằng động cơ điện 1080','Cái',null,'{}'::text[]),
('Máy đầm bàn loại cầm tay, model: ZW-10, hiệu Fuki, hoạt động bằng điện 220V-50Hz, công suất: 2200W, mới 100%','Cái',null,'{}'::text[]),
('Máy Cắt Kim Loại Đặt Cố Định hiệu Daken, Model: D-2800','Cái',null,'{}'::text[]),
('Bồn nằm 500 lít màu xanh dương','Cái',null,'{}'::text[]),
('Máy cắt sắt công nghiệp, model: GQ50, công suất: 4kW, hiệu: Fuki, điện 380V-50Hz, mới 100%','Cái',null,'{}'::text[]),
('Máy uốn sắt công nghiệp, model: GW50, công suất: 4kW, hiệu: Fuki, điện 380V-50Hz, mới 100%','Cái',null,'{}'::text[]),
('GĂNG TAY XK CN 12','Đôi',null,'{}'::text[]),
('Que hàn thép Gemini GL52 D4.0 20kg/thùng','Kg',null,'{}'::text[]),
('Dầu nhờn Ciba Super Gear 140 GL 4L (1Thùng 6 bình)','Thùng',null,'{}'::text[]),
('Máy cắt sắt thủy lực loại cầm tay, hiệu: FUKI, model: RC20, công suất: 1100W, gồm động cơ điện 220V-50Hz, hàng mới 100%','Cái',null,'{}'::text[]),
('Máy đục bê tông cầm tay 8816','Cái',null,'{}'::text[]),
('Máy đầm dùi cầm tay, model: ZN-70, hiệu Fuki, hoạt động bằng điện 220V-50Hz, công suất:1500W, mới 100%','Cái',null,'{}'::text[]),
('Máy đầm dùi loại cầm tay, model: ZN-90, hiệu Fuki, hoạt động bằng điện 220V-50Hz, công suất: 2200W, mới 100%','Cái',null,'{}'::text[]),
('Thép cây D10 CB500V','Kg',null,'{}'::text[]),
('Thép cây D12 CB500V','Kg',null,'{}'::text[]),
('Thép cây D16 CB500V','Kg',null,'{}'::text[]),
('Thép cây D20 CB500V','Kg',null,'{}'::text[]),
('Thép cây D25 CB500V','Kg',null,'{}'::text[]),
('Thép cây D32 CB500V','Kg',null,'{}'::text[]),
('Thép cuộn D6 CB240T','Kg',null,'{}'::text[]),
('Thép cây D28 CB500V','Kg',null,'{}'::text[]),
('Thép cuộn D8 CB300V','Kg',null,'{}'::text[]),
('Phụ gia bê tông chống thấm Sika Latex 25L','Lít',null,array['Sika latex TH 25L']::text[]),
('Vữa rót Sikagrout 214-11','Kg',null,'{}'::text[]),
('Chất ngăn nước Sikaproof membrane','Kg',null,'{}'::text[]),
('Sikadur 31CF','Kg',null,array['Chất kết dính Sikadur-31 CF Normal (AB) (1,2kg/set)']::text[]),
('Chất tẩy gỉ B05','Lít',null,'{}'::text[]),
('Súng bơm keo Hilti','Cái',null,array['Súng bơm HDM 500']::text[]),
('Keo Hilti HIT-RE 500 V4','Tuýp',null,'{}'::text[]),
('Băng cản nước Sika Waterbar V-20 VN','Mét',null,'{}'::text[]),
('Sikafloor 2 Syntop 1 VN','Kg',null,'{}'::text[]),
('Sika Refit 2000','Kg',null,'{}'::text[]),
('Lớp phủ sàn Sikafloor Chapdur Grey 25kg','Kg',null,'{}'::text[]),
('Ống đựng keo HIT-CB 500','Cái',null,'{}'::text[]),
('Chi tiết 8 (V-150x50x6, hàn râu thép D10), MKNN','m',null,'{}'::text[]),
('Chi tiết 9 (V-340x150x4 hàn râu thép D10), MKNN','m',null,'{}'::text[]),
('Chi tiết 10 (V-400x150x4, hàn râu thép D10), MKNN','m',null,'{}'::text[]),
('Thép L-50x50x6','m',null,'{}'::text[]),
('Tấm grating loại 1','Tấm',null,'{}'::text[]),
('Tấm grating loại 2','Tấm',null,'{}'::text[]),
('Tấm grating loại 3','Tấm',null,'{}'::text[]),
('Tấm grating loại 4','Tấm',null,'{}'::text[]),
('Tấm grating loại 5','Tấm',null,'{}'::text[]),
('Container 20''DC (mới - làm kho)','Cái',null,array['Container kho']::text[]),
('Container 20''VP (cũ, đã qua sử dụng - làm văn phòng)','Cái',null,array['Container văn phòng']::text[]),
('Phí vận chuyển, nâng hạ 02 container 20 feet','Chuyến',null,'{}'::text[]),
('Xe lu rung Mikasa MRH-601DS (đã qua sử dụng)','Chiếc',null,'{}'::text[]),
('Dầu nhờn Castrol Hyspin AWS68/209L','Phuy',null,'{}'::text[]),
('Dầu nhờn Castrol CRB TurboMax 20W50 CI4/209L','Phuy',null,'{}'::text[]),
('Cước vận chuyển (Hồ Chí Minh - Sóc Trăng)','Chuyến',null,array['Cước vận chuyển từ Hồ Chí Minh đến Sóc Trăng']::text[]),
('Bột bả nội thất cao cấp Jotun Putty Interior Premium 40Kg','Bao','VLXD0315',array['Bột bả nội thất cao cấp 40Kg','JOTUN BỘT TRÉT CAO CẤP NỘI THẤT 40KG','Jotun Interior Putty','Bột bả nội thất']::text[]),
('Essence Sơn lót chống kiềm Easy Primer 18L','Thùng','VLXD0316',array['Essence Sơn lót chống kiềm 18L','ESSENCE SƠN LÓT CHỐNG KIỀM 18L','Jotun Essence Easy Primer','Sơn lót nội thất']::text[]),
('Sơn Essence Dễ Lau Chùi Easy Clean 18L (RAL 9002)','Thùng','VLXD0334',array['Sơn Essence Dễ Lau Chùi 18L','SƠN ESSENCE DLC 18L','Sơn Essence Easy Clean 18L RAL 9002','Sơn phủ tường nội thất']::text[]),
('Bột bả ngoại thất Nippon Weatherbond Skimcoat 40Kg','Bao','VLXD0410',array['Nippon Weatherbond Skimcoat (40kg/bao)','Nippon Weatherbond Skimcoat 40kg','NIPPON WEATHERBOND SKIMCOAT','Bột bả ngoại thất (40kg/bao)']::text[]),
('Sơn lót ngoại thất Nippon Weatherbond Sealer 18L','Thùng','VLXD0411',array['Nippon Weatherbond Sealer (18L/thùng)','Nippon Weatherbond Sealer 18L','NIPPON WEATHERBOND SEALER','Sơn lót ngoại thất (18L/thùng)']::text[]),
('Sơn phủ ngoại thất Nippon Weatherbond 0597 JT 18L','Thùng',null,'{}'::text[]),
('Sơn phủ ngoại thất Nippon Weatherbond T2994S 18L','Thùng',null,'{}'::text[]),
('Bột bả nội thất Nippon Interior Skimcoat 40Kg','Bao',null,array['Bột trét Interior Skimcoat (BD) 40Kg']::text[]),
('Sơn lót nội thất Nippon Interior Sealer 18L','Thùng',null,'{}'::text[]),
('Sơn phủ nội thất Nippon Super Easy Wash RAL9002 17L','Thùng',null,'{}'::text[]),
('Cước vận chuyển từ KCN Biên Hòa 2 đi Sóc Trăng (TP Cần Thơ)','Chuyến',null,'{}'::text[]),
('Lưới thép hàn HLC A6 (Ø6 a 200 x 200)mm - S1: 8000 x 2400mm','Tấm',null,'{}'::text[]),
('Thép hộp kẽm 50x50 dày 2mm dài 6m','cây',null,'{}'::text[]),
('Giàn giáo kẽm 1,7m có đầu dày 2mm, trọng lượng 12kg','khung',null,'{}'::text[]),
('Mâm giàn giáo mạ kẽm dùng cho giáo H 1,7m','Cái',null,array['Mâm giàn giáo kẽm']::text[]),
('Thép hộp kẽm 50x100 dày 2mm dài 6m','cây',null,'{}'::text[]),
('Ván fim 1220 x 2440 dày 18mm','Tấm',null,'{}'::text[]),
('Chéo giàn giáo kẽm 1,96m dày 1,0mm ốp bo chống gãy trọng lượng 1,7 - 1,8kg dùng cho giáo 1,7m','Cái',null,'{}'::text[]),
('Ống tuýp kẽm D49 dày 1,8mm dài 6m','cây',null,array['Thép ống mạ kẽm D49 dài 6m','Ống thép kẽm D49 dày 1,8mm dài 6m']::text[]),
('Ống tuýp kẽm D49 dày 2mm dài 6m','cây',null,'{}'::text[]),
('Thang giàn giáo mạ kẽm dùng cho giáo H 1,7m','Cái',null,'{}'::text[]),
('Kích U34 x 500','cây',null,'{}'::text[]),
('Lưới bao che giàn giáo','m²',null,'{}'::text[]),
('Khóa cùm tĩnh D49','Cái',null,'{}'::text[]),
('Côn thép D16','cây',null,'{}'::text[]),
('Chống nêm kẽm D49 dài 2m','cây',null,'{}'::text[]),
('Kích chân đế 34 x 500','cây',null,'{}'::text[]),
('Ty ren D16 dài 1m','cây',null,'{}'::text[]),
('Ống tuýp kẽm D42 dày 1,8mm dài 6m','cây',null,'{}'::text[]),
('Chống tăng kẽm 4m dày 2mm trọng lượng 11kg','cây',null,'{}'::text[]),
('Bát ren D16','Cái',null,array['Bát chuồn D16']::text[]),
('Cùm xoay D42&49 giàn giáo','Cái',null,array['Khóa cùm xoay D49']::text[]),
('Ty ren D16 dài 3m','cây',null,'{}'::text[]),
('Ống tuýp kẽm D42 dày 1,8mm dài 2,5m','cây',null,'{}'::text[]),
('Bát chuồn D16','Cái',null,'{}'::text[]),
('Kê Sàn 20-25 V2','Cái',null,'{}'::text[]),
('Con kê bê tông 35/40/45/50','Viên',null,'{}'::text[]),
('Kê dầm 35-40','Viên',null,'{}'::text[]),
('Kê thép sàn H8','Viên',null,'{}'::text[]),
('Kê dầm 45-50','Viên',null,'{}'::text[]),
('Kê Sàn 20-25','Viên',null,'{}'::text[]),
('Ống tuýp kẽm D42 dày 1,8mm dài 2m','cây',null,'{}'::text[]),
('Thép ống tuýp kẽm D49 dài 6m dày 1,5mm','cây',null,'{}'::text[]),
('Ty ren D17 dài 1m','cây',null,'{}'::text[]),
('Bát chuồn D17','Cái',null,'{}'::text[]),
('Ống 6m BS1139 ( 48.3 x 3.2 x 6000mm)','Cái',null,'{}'::text[]),
('Khoá cùm tĩnh BS1139','Cái',null,'{}'::text[]),
('Khoá cùm xoay BS1139','Cái',null,'{}'::text[]),
('Ống nối BS1139','Cái',null,'{}'::text[]),
('Mâm 3m BS1139','Cái',null,'{}'::text[]),
('Thang nhôm 6m','Cái',null,'{}'::text[]),
('Thép hộp kẽm 50x50 dày 1,4mm dài 6m','cây',null,'{}'::text[]),
('Thép hộp kẽm 50x100 dày 1,8mm dài 6m','cây',null,'{}'::text[]),
('Ty ren D17 dài 2,5m','cây',null,'{}'::text[]),
('Chống nêm kẽm D49 dài 1,5m có đầu','cây',null,'{}'::text[]),
('Giằng nêm kẽm D42 dài 0,55m','cây',null,'{}'::text[]),
('Thép tấm','Kg',null,'{}'::text[]),
('Thép tấm 6ly(2.0x6.0)','Kg',null,'{}'::text[]),
('Thép tấm 12(1.5m*6.0m)','Kg',null,'{}'::text[]),
('Thép hình I150x75','Kg',null,'{}'::text[]),
('Thép hình I200 x 100','Kg',null,'{}'::text[]),
('Thép hình I250x125','Kg',null,'{}'::text[]),
('Thép hình H125x125','Kg',null,'{}'::text[]),
('Thép tấm 8ly(2.0x6.0)','Kg',null,'{}'::text[]),
('Thép lá mạ kẽm','Kg',null,'{}'::text[]),
('Gạch lát 400x400 đỏ (Viglacera A1 Hạ Long)','Thùng',null,array['Gạch lát 40x40','Gạch chống nóng (6 viên/thùng) Viglacera Cotto 400x400']::text[]),
('Cáp đồng trần C240','Kg',null,array['Đồng trần M240','Cáp đồng trần M240mm2']::text[]),
('Con kê bê tông V3 - 25/30','Viên',null,'{}'::text[]),
('Con kê bê tông ĐN 35/40/45/50','Viên',null,'{}'::text[]),
('Con kê bê tông H7 - 70','Viên',null,'{}'::text[]),
('Con kê bê tông H8 - 80','Viên',null,'{}'::text[]),
('Phí vận chuyển','lần',null,'{}'::text[]),
('Tấm PRODECKSD mạ kẽm 75-200-600 dày 1.27mm BMT','m²','VLXD0144',array['PRODECK SD75-200-600 dày 1,27mm (BMT)','Tấm sàn deck H75W600 dày 1.27mm']::text[]),
('Bịt đầu H75','Cái','VLXD0145',array['Bịt đầu sóng dương']::text[]),
('Đinh hàn D16x110','Bộ','VLXD0260',array['Đinh hàn chống cắt D16L110']::text[]),
('Chi phí phát sinh do thay đổi phương án vận chuyển','Chuyến',null,array['Cước vận chuyển phát sinh từ Hải Phòng đi Dự án Nhiệt điện Long Phú 1']::text[]),
('Ống HDPE 25 x 2.0 PN12.5','Mét',null,'{}'::text[]),
('Tee 25 HDPE vặn răng','Cái',null,'{}'::text[]),
('Van PP 2 đầu rắc co 25 x 25 HDPE','Cái',null,'{}'::text[]),
('Đồng hồ nước DN20','Cái',null,'{}'::text[]),
('Tee 40-25 HDPE vặn răng','Cái',null,'{}'::text[]),
('Khâu răng ngoài 25 x 3/4" HDPE vặn răng','Cái',null,'{}'::text[]),
('Nối 25 HDPE vặn răng','Cái',null,'{}'::text[]),
('Ống nhựa PVC lưới dẻo 25mm x 50m (14.0kg) HS','Cuộn',null,'{}'::text[]),
('Co 90 25 HDPE PN16','Cái',null,'{}'::text[]),
('Keo dán ống 500gr BM','Lon',null,'{}'::text[]),
('Co sừng 110','Cái',null,'{}'::text[]),
('Co sừng 160','Cái',null,'{}'::text[]),
('Co sừng 200','Cái',null,'{}'::text[]),
('Co sừng 90','Cái',null,'{}'::text[]),
('Co sừng 60','Cái',null,'{}'::text[]),
('Thép V65x65x6lyx6m (Mạ kẽm nhúng nóng)','Kg',null,array['Thép V65x65x6lyx6m (MKNN)']::text[]),
('Thép tấm 8ly (Mạ kẽm nhúng nóng)','Kg',null,array['Thép tấm 8ly (MKNN)']::text[]),
('Thép gân D10x11.7m (Mạ kẽm nhúng nóng)','Kg',null,array['Thép gân D10x11.7m (MKNN)']::text[]),
('Thép gân D12x11.7m (Mạ kẽm nhúng nóng)','Kg',null,array['Thép gân D12x11.7m (MKNN)']::text[]),
('Thép V50x50x6lyx6m (Mạ kẽm nhúng nóng)','Kg',null,array['Thép V50x50x6lyx6m (MKNN)']::text[]),
('Thép tấm 20ly (Mạ kẽm nhúng nóng)','Kg',null,array['Thép tấm 20ly (MKNN)']::text[]),
('Thép V90x90x7lyx6m (Mạ kẽm nhúng nóng)','Kg',null,array['Thép V90x90x7lyx6m (MKNN)']::text[]),
('Thép tấm 4ly (Mạ kẽm nhúng nóng)','Kg',null,array['Thép tấm 4ly (MKNN)']::text[]),
('Thép tấm 5ly (Mạ kẽm nhúng nóng)','Kg',null,array['Thép tấm 5ly (MKNN)']::text[]),
('Thép tấm 6ly (Mạ kẽm nhúng nóng)','Kg',null,array['Thép tấm 6ly (MKNN)']::text[]),
('Thép tấm 10ly (Mạ kẽm nhúng nóng)','Kg',null,array['Thép tấm 10ly (MKNN)']::text[]),
('Thép 14mm CB300V (J)','Kg',null,array['Thép 14mm CB300V (J) - NCC Gia Công Trí Việt (thầu phụ VinaSteel)']::text[]),
('Thép 18mm CB300V (J)','Kg',null,array['Thép 18mm CB300V (J) - NCC Gia Công Trí Việt (thầu phụ VinaSteel)']::text[]),
('Thép tấm (Mạ kẽm nhúng nóng)','Kg',null,array['Thép tấm (MKNN)']::text[]),
('Thép U120x6m (Mạ kẽm nhúng nóng)','Kg',null,array['Thép U120x6m (MKNN)']::text[]),
('Thép tấm gia công theo yêu cầu (Mạ kẽm nhúng nóng)','Kg',null,array['Thép tấm gia công theo yêu cầu (MKNN)']::text[]),
('Thép tấm 12ly (Mạ kẽm nhúng nóng)','Kg',null,array['Thép tấm 12ly (MKNN)']::text[]),
('Thép tấm 25ly (Mạ kẽm nhúng nóng)','Kg',null,array['Thép tấm 25ly (MKNN)']::text[]),
('Thép tấm gân 8ly (Mạ kẽm nhúng nóng)','Kg',null,'{}'::text[]),
('Thép tấm 16ly (Mạ kẽm nhúng nóng)','Kg',null,'{}'::text[]),
('Thép thanh tròn các loại (Mạ kẽm nhúng nóng)','Kg',null,'{}'::text[]),
('Thép tấm 2ly (Mạ kẽm nhúng nóng)','Kg',null,'{}'::text[]),
('Thép V50x50x3lyx6m (Mạ kẽm nhúng nóng)','Kg',null,'{}'::text[])
on conflict (lower(regexp_replace(btrim(name), '\s+', ' ', 'g'))) do update set
  aliases = coalesce((select array_agg(distinct a) from unnest(public.materials.aliases || excluded.aliases) a), '{}'),
  code = coalesce(public.materials.code, excluded.code);
insert into public.supplier_materials (supplier_id, material_id, unit_price, vat_rate, note)
select s.id, m.id, v.price, v.vat, v.note from (values
('AnNam','giầy bảo hộ lao động bh08-2',null::numeric,null::numeric,null),
('AnNam','mũ bhlđ thủy dương n20',null::numeric,null::numeric,null),
('AnNam','áo phản quang',null::numeric,null::numeric,null),
('AnNam','kính bhlđ ev105 trắng',null::numeric,null::numeric,null),
('AnNam','mũ bhlđ (senda vn l2)',null::numeric,null::numeric,null),
('AnNam','giày bảo hộ lao động',null::numeric,null::numeric,null),
('AnNam','kính bhlđ y2221',null::numeric,null::numeric,null),
('AnNam','dây cẩu bạt 3t6m',null::numeric,null::numeric,null),
('AnNam','dây cẩu bạt 3 tấn x 4 mét',null::numeric,null::numeric,null),
('AnNam','dây cẩu bạt 3t3m',null::numeric,null::numeric,null),
('AnNam','dây cẩu bạt 3t5m',null::numeric,null::numeric,null),
('AnNam','dây phản quang 5cm',null::numeric,null::numeric,null),
('AnNam','màng cuộn nilon pe',null::numeric,null::numeric,null),
('AnNam','dây đai nâng hạ hàng hóa loại 5t dài 6m',null::numeric,null::numeric,null),
('AnNam','găng tay tráng phủ cao su',null::numeric,null::numeric,null),
('AnNam','ủng bhlđ',null::numeric,null::numeric,null),
('AnNam','dây toàn thân kukje màu nâu k051-33',null::numeric,null::numeric,null),
('AnNam','dây chống sốc 2 móc nhôm kukje tĩnh điện màu đỏ',null::numeric,null::numeric,null),
('AnNam','bình chữa cháy bột abc dophin dpa-abc4',null::numeric,null::numeric,null),
('AnNam','que hàn kim tín kt-6013 e6013-3.2mm',null::numeric,null::numeric,null),
('AnNam','que hàn kim tín kt-6013 e6013-4.0mm',null::numeric,null::numeric,null),
('AnNam','đinh vít sàn gỗ răng thưa',null::numeric,null::numeric,null),
('AnNam','đinh cnst45',null::numeric,null::numeric,null),
('AnNam','đá cắt 107.1,2.16 xanh',null::numeric,null::numeric,null),
('AnNam','polishing accessory - dĩa xoàn kc vàng rãnh hp 100 ( act - thép không gỉ ) mới 100%.',null::numeric,null::numeric,null),
('AnNam','lưỡi cưa gỗ 110x20mm t30 - 2608644315',null::numeric,null::numeric,null),
('AnNam','gạch bê tông viên 80x55x35mm ( con kê bê tông nlsg 75w)',null::numeric,null::numeric,null),
('AnNam','gạch bê tông viên 45x55x26mm (con kê bê tông nlsg 35/40/45/50)',null::numeric,null::numeric,null),
('AnNam','que hàn kobe lb5218 - 4.0',null::numeric,null::numeric,null),
('AnNam','màng công trình phú phát 4m',null::numeric,null::numeric,null),
('AnNam','găng tay hàn',null::numeric,null::numeric,null),
('AnNam','gạch bê tông viên 65x50x33mm (con kê bê tông nlsg 45/55/60)',null::numeric,null::numeric,null),
('AnNam','đèn pin',null::numeric,null::numeric,null),
('AnNam','que hàn sắt kim tín kt421 d2.5 20kg/thùng',null::numeric,null::numeric,null),
('AnNam','bao pp',null::numeric,null::numeric,null),
('AnThinh','cát vàng',null::numeric,null::numeric,null),
('AnThinh','đá 0x4',null::numeric,null::numeric,null),
('AnThinh','đá mi',null::numeric,null::numeric,'Vat tu MOI, KHAC voi Da 0x4 (nguoi dung xac nhan lai ngay 2026-09-10, dao nguoc quyet dinh truoc do coi la alias).'),
('AnThinh','thép phi 10',null::numeric,null::numeric,null),
('AnThinh','xi măng',null::numeric,null::numeric,null),
('AnThinh','đá 1x2',null::numeric,null::numeric,'Mat hang MOI tu Dot 3 (nguoi dung xac nhan 2026-09-22), khac voi Da 0x4 va Da mi.'),
('AnThinh','kẽm buộc',null::numeric,null::numeric,'Mat hang MOI tu Dot 3 (nguoi dung xac nhan 2026-09-22).'),
('AnThinh','thép mạ nhôm kẽm',null::numeric,null::numeric,'Mat hang MOI tu Dot 5 (hoa don nhap 12/10/2026 ghi ''Thep ma nhom kem'' 25 kg; kho/PDN 122A ghi Ton phang 7 m). Nguoi dung xac nhan lay ten theo hoa don, kg.'),
('AnThinh','thép phi 6',null::numeric,null::numeric,'Mat hang MOI tu Dot 5 (hoa don nhap 17/10/2026, 103,6 kg @20.007; nguoi dung yeu cau chia theo ty le gia tri TV:VD). Khac Thep phi 10 (cay).'),
('AnThinh','thép phi 8',null::numeric,null::numeric,'Mat hang MOI tu Dot 6 (hoa don C26-80 ngay 20/10/2026, 860 kg @15.909; 100% Vien Dong). Khac Thep phi 10 (cay) va Thep phi 6 (kg).'),
('ChauThoi','cọc vuông btct 35x35 (cm)',null::numeric,null::numeric,null),
('ChauThoi','mối nối cọc 35x35 (cm): 4x(250x250x12)mm',null::numeric,null::numeric,null),
('CongHieu','bịt sóng đầu dương',null::numeric,null::numeric,null),
('DangLe','gạch block 20 - kt: 19 x 19 x 39cm',null::numeric,null::numeric,null),
('DangLe','gạch thẻ - kt: 4 x 8 x 18cm',null::numeric,null::numeric,null),
('DangLe','gạch ống kt: 8 x 8 x 18cm',null::numeric,null::numeric,null),
('DangLe','gạch block 10 - kt: 19 x 10 x 39cm',null::numeric,null::numeric,null),
('DatViet','ván ép phủ phim 1220 x 2440 x 18mm',null::numeric,null::numeric,null),
('DatViet','ván ép phủ phim 1220 x 2440 x 12mm',null::numeric,null::numeric,null),
('DatViet','ván ép phủ phim 1220 x 2440 x 15mm',null::numeric,null::numeric,null),
('DuongHoang','đèn pha 200w, model est-tgd7070-200w 220v 6500k, hiệu est, mới 100%',null::numeric,null::numeric,null),
('DuongHoang','đầu cos bít sc10',null::numeric,null::numeric,null),
('DuongHoang','cầu chì tép (10cái/hộp)',null::numeric,null::numeric,null),
('DuongHoang','cầu chì sứ (20cái/hộp)',null::numeric,null::numeric,null),
('DuongHoang','đầu cos bít sc25',null::numeric,null::numeric,null),
('DuongHoang','cvv1.5x3l - cáp điện lion - cvv 3x1.5 - 300/500v',null::numeric,null::numeric,null),
('DuongHoang','cvv4.0x3l - cáp điện lion - cvv 3x4 - 300/500v',null::numeric,null::numeric,null),
('DuongHoang','cvv10x4l - dây, cáp điện cvv 4x10 - 0.6/1kv',null::numeric,null::numeric,null),
('DuongHoang','f013-6eco - phích cắm di động pce 16a 3p 230v, 6h, ip44',null::numeric,null::numeric,null),
('DuongHoang','f213-6eco - ổ cắm nối pce 16a 3p 230v 6h ip44',null::numeric,null::numeric,null),
('DuongHoang','abn104c4p100 - áp tô mát (cầu dao điện tự động) abn 104c 100a',null::numeric,null::numeric,null),
('DuongHoang','abn204c4p150 - áp tô mát (cầu dao điện tự động) abn 204c 150a',null::numeric,null::numeric,null),
('DuongHoang','32grhs30a - cầu dao tự ngắt khi rò dòng và quá tải 32grhs 30ma 30a',null::numeric,null::numeric,null),
('DuongHoang','me-43 - ctđt 3 pha 1 giá 3x5(100)a, 3x220/380v-3x230/400v, ccx1',null::numeric,null::numeric,null),
('DuongHoang','4621x1.2 - tủ 400x600x210x1.2',null::numeric,null::numeric,null),
('DuongHoang','tfp30/40 - ống gân xoắn ospen 30/40',null::numeric,null::numeric,null),
('DuongHoang','dây cáp điện cvv 2.5 mm² x 3c',null::numeric,null::numeric,null),
('DuongHoang','32grhs30a - cầu dao tự ngắt khi rò dòng và quá tải 32grhs 30a',null::numeric,null::numeric,null),
('DuongHoang','abn104c4p100 - cầu dao điện tự động abn 104c 100a',null::numeric,null::numeric,null),
('DuongHoang','abn204c4p150 - cầu dao điện abn 204c 150a',null::numeric,null::numeric,null),
('DuongHoang','4625x1.2 - tủ 400x600x250x1.2',null::numeric,null::numeric,null),
('DuongHoang','mpn2-113 - ổ cắm công nghiệp gắn nổi 2p+e 16a ip44',null::numeric,null::numeric,null),
('DuongHoang','mpn2-013 - phích cắm công nghiệp 2p+e 16a ip44',null::numeric,null::numeric,null),
('DuongHoang','đèn pha 200w, model est-tgd5054-200w 220v 6500k, hiệu est, mới 100%',null::numeric,null::numeric,null),
('DuongHoang','mũi khoan tháp',null::numeric,null::numeric,null),
('DuongHoang','đế + cầu chì',null::numeric,null::numeric,null),
('DuongHoang','đèn báo pha',null::numeric,null::numeric,null),
('DuongHoang','đầu cos bít sc16',null::numeric,null::numeric,'Vat tu MOI xuat hien Dot 4 (nguoi dung xac nhan 2026-09-10 la mat hang moi, khac SC10/SC25).'),
('DuongHoang','đèn báo phi 22 220v',null::numeric,null::numeric,'Vat tu MOI xuat hien Dot 4 (nguoi dung xac nhan 2026-09-10).'),
('DuongHoang','ebn53c30a - cầu dao tự ngắt khi rò dòng và quá tải ebn 53c 30ma 30a',null::numeric,null::numeric,'Vat tu MOI xuat hien Dot 4 (nguoi dung xac nhan 2026-09-10, khac dong 32GRHS30A da co).'),
('DuongHoang','mpn2-124 - ổ cắm công nghiệp gắn nổi 3p+e 32a ip44',null::numeric,null::numeric,'Vat tu MOI xuat hien Dot 4 (nguoi dung xac nhan 2026-09-10, khac MPN2-113/MPN2-013 da co).'),
('DuongHoang','6830x1.2 - tủ 600x800x300x1.2',null::numeric,null::numeric,'Vat tu MOI xuat hien Dot 4 (nguoi dung xac nhan 2026-09-10, khac 4621X1.2/4625X1.2 da co).'),
('DuongHoang','cầu đấu nối điện: hyt-1003',null::numeric,null::numeric,'Vat tu MOI xuat hien Dot 4 (nguoi dung xac nhan 2026-09-10).'),
('DuongHoang','phích cắm công nghiệp 3 chấu 16a type-013',null::numeric,null::numeric,'Vat tu MOI xuat hien Dot 4 (nguoi dung xac nhan 2026-09-10, khac F013-6ECO da co - NCC dung ma hang moi ''TYPE-0xx'').'),
('DuongHoang','ổ cắm di động công nghiệp 3 chấu 16a type-213',null::numeric,null::numeric,'Vat tu MOI xuat hien Dot 4, cung dong ma ''TYPE-0xx'' voi Phich cam TYPE-013 va O cam TYPE-113 (suy luan nhat quan tu quyet dinh cua nguoi dung, chua hoi rieng).'),
('DuongHoang','ổ cắm nổi công nghiệp 3 chấu 16a type-113',null::numeric,null::numeric,'Vat tu MOI xuat hien Dot 4, cung dong ma ''TYPE-0xx'' voi Phich cam TYPE-013 va O cam TYPE-213 (suy luan nhat quan tu quyet dinh cua nguoi dung, chua hoi rieng).'),
('DuongHoang','tfp65/85 - ống gân xoắn ospen 65/85',null::numeric,null::numeric,'Mặt hàng mới theo HĐ 39/40 (Đợt 5, 29/09/2026) - chờ xác nhận'),
('DuongHoang','dây cáp vặn xoắn abc 50mm² x 4c',null::numeric,null::numeric,'Mặt hàng mới theo HĐ 39/40 (Đợt 5, 29/09/2026) - chờ xác nhận'),
('DuongHoang','l50 - nối cáp 50 mm²',null::numeric,null::numeric,'Mặt hàng mới theo HĐ 39/40 (Đợt 5, 29/09/2026) - chờ xác nhận'),
('DuongHoang','dây cáp điện cv/lf 2.5 mm²',null::numeric,null::numeric,null),
('DuongHoang','dây cáp điện cv/lf 1.5 mm²',null::numeric,null::numeric,null),
('Ecotherms','tấm cách nhiệt eco xps foam tt36kg/m3 (600x1200x50)mm',null::numeric,null::numeric,null),
('GPS','gps filter 25mm',null::numeric,null::numeric,null),
('GPS','gps filter 20mm',null::numeric,null::numeric,null),
('GPS','gps filter 30mm',null::numeric,null::numeric,null),
('GPS','gps membrane',null::numeric,null::numeric,null),
('GPS','gps linestop 2010',null::numeric,null::numeric,null),
('GPS','gps grout m60',null::numeric,null::numeric,null),
('GPS','gps sealant 889',null::numeric,null::numeric,null),
('GPS','súng bắn keo',null::numeric,null::numeric,null),
('GPS','gps waterstop v250',null::numeric,null::numeric,null),
('GPS','gps sp 58',null::numeric,null::numeric,null),
('GPS','vận chuyển',null::numeric,null::numeric,null),
('GPSVN','erostick 3mm cát',null::numeric,null::numeric,null),
('GPSVN','gps filler 2.5cm',null::numeric,null::numeric,null),
('GPSVN','vận chuyển',null::numeric,null::numeric,null),
('GPSVN','gps waterstop v250',null::numeric,null::numeric,null),
('GPSVN','gps membrane',null::numeric,null::numeric,null),
('GPSVN','dao hàn băng cản nước',null::numeric,null::numeric,null),
('GPSVN','gps grout m60',null::numeric,null::numeric,null),
('HaThanh','bê tông c10r28 độ sụt 12±2',null::numeric,null::numeric,null),
('HaThanh','bê tông c21r27 độ sụt 12±2',null::numeric,null::numeric,null),
('HaThanh','bê tông c21r28 độ sụt 12±2',null::numeric,null::numeric,null),
('HaThanh','bê tông c28r28 độ sụt 12±2',null::numeric,null::numeric,null),
('HaThanh','bê tông c35r28 độ sụt 12±2',null::numeric,null::numeric,null),
('HaThanh','bê tông m150r28 độ sụt 12±2',null::numeric,null::numeric,null),
('HaThanh','bê tông m150r28 độ sụt 14±2',null::numeric,null::numeric,null),
('HaThanh','bê tông lạnh c35r28 độ sụt 12±2',null::numeric,null::numeric,null),
('HaThanh','bù vận chuyển',null::numeric,null::numeric,null),
('HaThanh','bơm bê tông cần (cột, dầm)',null::numeric,null::numeric,null),
('HaThanh','bơm bê tông cần (cột, dầm) (tính theo ca)',null::numeric,null::numeric,null),
('HaThanh','bơm bê tông cần (sàn, móng)',null::numeric,null::numeric,null),
('HaThanh','bơm bê tông cần (sàn, móng) (tính theo ca)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (cột, đường ống 100m)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (cột, đường ống 55m)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (cột, đường ống 80m)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (cột, đường ống 85m)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (móng, đường ống 70m)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (nền, đường ống 0 - 50m)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (nền, đường ống 0 - 50m) (tính theo ca)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (nền, đường ống 75m)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (nền, đường ống 85m)',null::numeric,null::numeric,null),
('HaThanh','chuyển chân bơm',null::numeric,null::numeric,null),
('HaThanh','hoãn ca bơm',null::numeric,null::numeric,null),
('HaThanh','rời ca bơm',null::numeric,null::numeric,null),
('HaThanh','xe bồn chở nước',null::numeric,null::numeric,null),
('HaThanh','bê tông c28r7 độ sụt 12±2',null::numeric,null::numeric,null),
('HaThanh','bơm bê tông cần (cột, dầm) (trên 42m) (tính theo ca)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (hố ga, đường ống 70m) (tính theo ca)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (hố ga, đường ống 81m) (tính theo ca)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (mương, đường ống 50m)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (mương, đường ống 60m)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (nền, đường ống 45m) (tính theo ca)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (nền, đường ống 50m) (tính theo ca)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (nền, đường ống 70m) (tính theo ca)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (nền, đường ống 91m)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (sàn, đường ống 50m) (tính theo ca)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (sàn, đường ống 60m)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (sàn, đường ống 60m) (tính theo ca)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (sàn, đường ống 70m)',null::numeric,null::numeric,null),
('HaThanh','bơm ngang (sàn, đường ống 85m)',null::numeric,null::numeric,null),
('HaThanh','vữa m75',1675000::numeric,8::numeric,null),
('HaThanh','bơm bê tông cần (sàn, móng) (trên 42m) (tính theo ca)',4730000::numeric,8::numeric,null),
('HaThanh','phụ thu ca bơm chờ',2484000::numeric,8::numeric,null),
('HaThanh','bơm ngang (sàn cao 19.5m, đường ống 50m)',170000::numeric,8::numeric,null),
('HaThanh','bơm ngang (sàn cao 19.5m, đường ống 70m)',194000::numeric,8::numeric,null),
('HoaiThanh','thép d12',null::numeric,null::numeric,null),
('HoaiThanh','cát vàng',null::numeric,null::numeric,null),
('HoaiThanh','thép d6',null::numeric,null::numeric,null),
('HoaiThanh','kẽm buộc',null::numeric,null::numeric,null),
('HoaiThanh','xi măng',null::numeric,null::numeric,null),
('HoaiThanh','đá 0x4',null::numeric,null::numeric,null),
('HoaiThanh','thép d8',null::numeric,null::numeric,null),
('HoaiThanh','đá mi',null::numeric,null::numeric,null),
('HoaiThanh','đá 1x2',null::numeric,null::numeric,null),
('HungAnh','ống pvc-u hệ mét(iso) dn 200 x 7.7mm pn8 - 4m',null::numeric,null::numeric,null),
('HungAnh','ống pvc-u hệ mét(iso) dn 160 x 6.2mm pn8 - 4m',null::numeric,null::numeric,null),
('HungAnh','ống pvc-u hệ mét(iso) dn 110 x 4.2mm pn8 - 4m',null::numeric,null::numeric,null),
('HungAnh','ống pvc-u hệ mét(iso) dn 60 x 2.3mm pn8 - 4m',null::numeric,null::numeric,null),
('HungAnh','keo dán pvc-u 1000gr(có chổi)',null::numeric,null::numeric,null),
('HungAnh','nối thẳng phun pvc-u dn 200 pn10',null::numeric,null::numeric,null),
('HungAnh','nối góc 45độ phun pvc-u iso dn 160 pn8',null::numeric,null::numeric,null),
('HungAnh','nối góc 45độ phun pvc-u iso dn 110 pn10',null::numeric,null::numeric,null),
('HungAnh','ống pvc-u hệ mét(iso) dn 200 x 3.9mm pn4 - 4m',null::numeric,null::numeric,null),
('HungAnh','nối góc 90độ phun pvc-u iso dn 160 pn10',null::numeric,null::numeric,null),
('HungAnh','ống pvc-u hệ mét(iso) dn 200 x 4.9mm pn5 - 4m',null::numeric,null::numeric,null),
('HungAnh','ống pvc-u hệ mét(iso) dn 27 x 1.6mm pn12.5 - 4m',null::numeric,null::numeric,null),
('HungAnh','ống pvc-u hệ mét(iso) dn 75 x 1.9mm pn5 - 4m',null::numeric,null::numeric,null),
('HungAnh','ống pvc-u hệ mét(iso) dn 160 x 3.2mm pn4 - 4m',null::numeric,null::numeric,null),
('HungAnh','nối thẳng phun pvc-u iso dn 160 pn6',null::numeric,null::numeric,null),
('HungAnh','nối góc 90độ phun pvc-u iso dn 110 pn10',null::numeric,null::numeric,null),
('HungAnh','nối thẳng phun pvc-u iso dn 200 pn6',null::numeric,null::numeric,null),
('HungAnh','đầu bịt phun pvc-u iso dn 110 pn6',null::numeric,null::numeric,null),
('HungAnh','ống pvc-u hệ mét(iso) dn 110 x 2.7mm pn5 - 4m',null::numeric,null::numeric,null),
('HungAnh','nối góc 45độ phun pvc-u iso dn 110 pn6',null::numeric,null::numeric,'Thêm Đợt 8 (09/10/2026), mặt hàng mới theo HSTT Đợt 8.'),
('HungAnh','đầu bịt phun pvc-u iso dn 160 pn6',null::numeric,null::numeric,'Thêm Đợt 8 (09/10/2026), mặt hàng mới theo HSTT Đợt 8.'),
('HungAnh','nối góc 45độ phun pvc-u iso dn 160 pn6',null::numeric,null::numeric,'Thêm Đợt 8 (09/10/2026), mặt hàng mới theo HSTT Đợt 8.'),
('HungAnh','đầu bịt phun pvc-u iso dn 200 pn6',null::numeric,null::numeric,'Thêm Đợt 8 (09/10/2026), mặt hàng mới theo HSTT Đợt 8.'),
('HungAnh','nối góc 45độ phun pvc-u iso dn 200 pn6',null::numeric,null::numeric,'Thêm Đợt 8 (09/10/2026), mặt hàng mới theo HSTT Đợt 8.'),
('HungAnh','ống pvc-u hệ mét(iso) dn 21 x 1.2mm pn10 - 4m',null::numeric,null::numeric,'Thêm Đợt 8 (09/10/2026), mặt hàng mới theo HSTT Đợt 8.'),
('LinhPhuong','gạch block - kt: 19 x 19 x 39cm',null::numeric,null::numeric,null),
('LinhPhuong','gạch thẻ - kt: 4 x 8 x 18cm',null::numeric,null::numeric,null),
('LinhPhuong','gạch ống kt: 8 x 8 x 18cm',null::numeric,null::numeric,null),
('LinhPhuong','gạch block - kt: 10 x 19 x 39cm',null::numeric,null::numeric,'Xuat hien tu Dot 3'),
('NganNam','ống cpvc sch40: dn150_6',null::numeric,null::numeric,null),
('NganNam','nối thẳng cpvc sch800 dn150_ 6"',null::numeric,null::numeric,null),
('NganNam','keo 724 cement (946ml/qt)',null::numeric,null::numeric,null),
('NganNam','keo hoạt động bề mặt ống nhựa pvc/cpvc bailey p1050 màu tím 946ml',null::numeric,null::numeric,null),
('NganNam','cước vận chuyển hàng giao công trình hđ thay thế',null::numeric,null::numeric,null),
('NgocGiau','thiết bị đo độ đường thẳng trên tường bằng tia laser dùng trong xây dựng, model: tyk12ls',null::numeric,null::numeric,null),
('NgocGiau','máy cắt sắt(355mm) makita - m2403b',null::numeric,null::numeric,null),
('NgocGiau','máy đục bê tông cầm tay bt8079a',null::numeric,null::numeric,null),
('NgocGiau','máy thổi bụi (khí) cầm tay hoạt động bằng pin hiệu dekton; model: m21-tl600m, màu xanh',null::numeric,null::numeric,null),
('NgocGiau','máy đục bê tông hiệu btec bt0810a',null::numeric,null::numeric,null),
('NgocGiau','máy mài góc(100mm). model: ga4030',null::numeric,null::numeric,null),
('NgocGiau','motor dùi rung bt zn70 - 1,5kw/220v điện',null::numeric,null::numeric,null),
('NgocGiau','bơm ly tâm, loại đặt chìm dưới nước, cửa hút: 4 inch, công suất: 2.2 kw, model: wqd45-7-1.1s, hiệu: fukiyama, hoạt động bằng điện 220v 50hz, mới 100%',null::numeric,null::numeric,null),
('NgocGiau','máy hàn que dùng điện zx7-300 e',null::numeric,null::numeric,null),
('NgocGiau','máy đầm cóc loại cầm tay, hiệu: fuki, model: hcd100, lực đầm: 20kn, gồm động cơ điện 220v 50hz',null::numeric,null::numeric,null),
('NgocGiau','động cơ nổ chạy bằng xăng( đốt trong kiểu piston) nhãn hiệu: shiruku, ký hiệu: gx200, công suất: 6.5hp',null::numeric,null::numeric,null),
('NgocGiau','máy xịt rửa áp lực cao bt391',null::numeric,null::numeric,null),
('NgocGiau','động cơ điện 1 pha. hiệu hoàng anh, model ha1.1kw -1450v/p',null::numeric,null::numeric,null),
('NgocGiau','máy mài góc(100mm/840w/ công tắc trượt). model:9556hn',null::numeric,null::numeric,null),
('NgocGiau','bơm nước super 1.5hp',null::numeric,null::numeric,null),
('NgocGiau','máy hàn mma200i',null::numeric,null::numeric,null),
('NgocGiau','máy hàn hồ quang kim loại mma415cl',null::numeric,null::numeric,null),
('NgocGiau','máy khoan búa cầm tay không chổi than hoạt động bằng pin ( không kèm pin và sạc) mod: 5213, điện áp 21v, hiệu drama, mới 100%',null::numeric,null::numeric,null),
('NgocGiau','máy cưa đĩa(185mm) makita 5806b',null::numeric,null::numeric,null),
('NgocGiau','máy cắt sắt gco230 - 0601b560k0',null::numeric,null::numeric,null),
('NgocGiau','máy cắt sắt(355mm) makita m2401b',null::numeric,null::numeric,null),
('NgocGiau','động cơ nổ chạy bằng xăng( đốt trong kiểu piston) nhãn hiệu: shiruku, ký hiệu: gx200, công suất:6.5hp',null::numeric,null::numeric,null),
('NgocGiau','máy mài cầm tay 1086a',null::numeric,null::numeric,null),
('NgocGiau','máy đục bê tông cầm tay cla8010',null::numeric,null::numeric,null),
('NgocGiau','máy bơm nước spw 1100- a16, 220v-1100w',null::numeric,null::numeric,null),
('NgocGiau','cây hàn hasoon 25',null::numeric,null::numeric,null),
('NgocGiau','máy cưa gỗ cầm tay 7013',null::numeric,null::numeric,null),
('NgocGiau','dây bơm bùn 5m, phụ kiện của máy bơm bùn, hiệu:fuki',null::numeric,null::numeric,null),
('NgocGiau','máy cưa gỗ 6185',null::numeric,null::numeric,null),
('NgocGiau','đá cắt meifeng dc 355gc',null::numeric,null::numeric,null),
('NgocGiau','lưỡi cưa gỗ meifeng 180*60t (2024cq-24004)',null::numeric,null::numeric,null),
('NgocGiau','máy khoan đa năng(26mm) makita hr2670x5',null::numeric,null::numeric,null),
('NgocGiau','bơm đặt chìm dưới nước, hiệu: fukiyama, model: 2dk-20, điện 220v-50hz, công suất: 3 hp',null::numeric,null::numeric,null),
('NgocGiau','máy khoan cầm tay hoạt động bằng pin, hiệu dekton, model m21-rh2603xpro, màu olive',null::numeric,null::numeric,null),
('NgocGiau','máy khoan 13li bosch gsb550-06011a15k0',null::numeric,null::numeric,null),
('NgocGiau','máy mài góc gws 7-100t',null::numeric,null::numeric,null),
('NgocGiau','máy đục bê tông cầm tay 8268g',null::numeric,null::numeric,null),
('NgocGiau','máy bơm nước cao áp hồng ký super 1.5hp hkp-d-19-25-1.1',null::numeric,null::numeric,null),
('NgocGiau','máy cắt kim loại đặt cố định hiệu dekton, model: dk-255b',null::numeric,null::numeric,null),
('NgocGiau','thước gạt dài 2m, phụ kiện của máy đầm thước cầm tay, bằng thép',null::numeric,null::numeric,null),
('NgocGiau','dây đầm rung 45mm x 6m, phụ kiện của máy đầm rung loại cầm tay, hiệu: fuki',null::numeric,null::numeric,null),
('NgocGiau','máy nổ zh1133 nd',null::numeric,null::numeric,null),
('NgocGiau','thước gạt dài 3m, phụ kiện của máy đầm thước cầm tay, bằng thép',null::numeric,null::numeric,null),
('NgocGiau','máy cưa gỗ cầm tay fico fc-185a',null::numeric,null::numeric,null),
('NgocGiau','máy bơm nước ly tâm đặt chìm dưới nước, nhãn hiệu: haitun. ký hiệu: qdx10-15-1.1. công suất 1.1kw-220v',null::numeric,null::numeric,null),
('NgocGiau','máy khoan động lực gsb 600',null::numeric,null::numeric,null),
('NgocGiau','dây đầm rung 60mm x 6m, dây của máy đầm, hiệu fuki',null::numeric,null::numeric,null),
('NgocGiau','máy cắt sắt loại để bàn hoạt động bằng động cơ điện bt357a',null::numeric,null::numeric,null),
('NgocGiau','dây bơm bùn 5m, phụ kiện của máy bơm bùn, hiệu: fuki',null::numeric,null::numeric,null),
('NgocGiau','mốp xốp cách nhiệt',null::numeric,null::numeric,null),
('NgocGiau','thép dây mạ kẽm 3.0mm',null::numeric,null::numeric,null),
('NgocGiau','thép mạ kẽm',null::numeric,null::numeric,null),
('NgocGiau','máy khoan đá loại cố định hiệu dca azz250 cs 3800w',null::numeric,null::numeric,null),
('NgocGiau','mũi khoan ống - hiệu tpc - kích thước: 108x350mm',null::numeric,null::numeric,null),
('NgocGiau','mũi khoan ống hiệu tpc 168x350mm',null::numeric,null::numeric,null),
('NgocGiau','mũi khoan ống hiệu tpc 220x350mm',null::numeric,null::numeric,null),
('NgocGiau','mũi khoan ống hiệu tpc 245x350mm',null::numeric,null::numeric,null),
('NgocGiau','máy đầm cóc loại cầm tay, hiệu: fuki, model: rm80, công suất: 7.5hp, gồm động cơ xăng, hàng mới 100%',null::numeric,null::numeric,null),
('NgocGiau','xe rùa xr.n065.020.bh76358020.06',null::numeric,null::numeric,null),
('NgocGiau','xe rùa xr.n063.020.bh76358020.06',null::numeric,null::numeric,null),
('NgocGiau','xe rùa xr.n063.020.bh76358020.02',null::numeric,null::numeric,null),
('NgocGiau','đá cắt t41-180x2x22 wa46 pbf inox xanh',null::numeric,null::numeric,null),
('NgocGiau','đá cắt t41-125x1.2x22 wa46 pbf inox xanh',null::numeric,null::numeric,null),
('NgocGiau','đá cắt t41-107x1.2x16 wa 46 rbf inox xanh',null::numeric,null::numeric,null),
('NgocGiau','đá mài t27-125x6x22 a24 qbf xanh',null::numeric,null::numeric,null),
('NgocGiau','chất kết dính đi từ silicone apollo acrylic a100',null::numeric,null::numeric,null),
('NgocGiau','chất bịt kín, bọt nở apollo foam - straw',null::numeric,null::numeric,null),
('NgocGiau','máy bơm nước spw 1500- a19, 220v-1500w',null::numeric,null::numeric,null),
('NgocGiau','máy mài góc(100mm/540w/công tắc đuôi) makita-m0910b',null::numeric,null::numeric,null),
('NgocGiau','máy bơm tjsw 1100',null::numeric,null::numeric,null),
('NgocGiau','dây bơm nước của máy bơm nước áp lực cao, chất liệu: pvc, 8.5mm x 15m, hiệu: fukiyama, mới 100%',null::numeric,null::numeric,null),
('NgocGiau','bơm đặt chìm dưới nước, hiệu: fukiyama, model: 2dk-20, điện 220v-50hz, công suất: 3 hp, mới 100%',null::numeric,null::numeric,null),
('NgocGiau','dây đầm rung 60mm x 6m, dây của máy đầm, hiệu fuki, mới 100%',null::numeric,null::numeric,null),
('NgocGiau','dây bơm bùn 5m, phụ kiện của máy bơm bùn, hiệu: fuki, mới 100%',null::numeric,null::numeric,null),
('NgocGiau','thước gạt dài 3m, phụ kiện của máy đầm thước cầm tay, bằng thép, hàng mới 100%',null::numeric,null::numeric,null),
('NgocGiau','ống dẫn hơi bằng nhựa pvc và sợi cotton hiệu bga bga8.5wg5',null::numeric,null::numeric,null),
('NgocGiau','ống cao su lưu hóa đã được gia cố với vật liệu dệt, có kèm phụ kiện ghép nối loại phi 50mm, dài 5,7m -5,9m',null::numeric,null::numeric,null),
('NgocGiau','ống cao su lưu hóa đã được gia cố với vật liệu dệt,có kèm phụ kiện ghép nối loại phi 50mm, dài 3,7m-3,9m',null::numeric,null::numeric,null),
('NgocGiau','lưỡi cắt 255x25x40t',null::numeric,null::numeric,null),
('NgocGiau','vít tole sắt 25 50kg',null::numeric,null::numeric,null),
('NgocGiau','vít tole sắt 50 20kg',null::numeric,null::numeric,null),
('NgocGiau','sửa chữa đầm bàn shiruku: thay nhớt + bình xăng con',null::numeric,null::numeric,null),
('NgocGiau','sửa chữa đầm bàn shiruku: làm hơi + pittong + thay nhớt',null::numeric,null::numeric,null),
('NgocGiau','sửa chữa đầm bàn shiruku: thay dây coro + thay nhớt',null::numeric,null::numeric,null),
('NgocGiau','sửa chữa máy xăng shiruku: thay chụp gió + chụp dựt',null::numeric,null::numeric,null),
('NgocGiau','sửa chữa đầm cóc fuki: thay nhớt + làm hơi pittong',null::numeric,null::numeric,null),
('NgocGiau','sửa chữa quấn motor bơm chìm rác thải spw',null::numeric,null::numeric,null),
('NgocGiau','sửa chữa thay đạn đầu bơm fuki (6 lần)',null::numeric,null::numeric,null),
('NgocGiau','sửa chữa thay bộ đầm cóc pro',null::numeric,null::numeric,null),
('NgocGiau','bộ kit bơm dầu điện ch8020dc 12v/24v 40l/p tự động- 24v 40l/p cò tự động',null::numeric,null::numeric,null),
('NgocGiau','thùng vuông 1000l',null::numeric,null::numeric,null),
('NgocGiau','mũi khoan bê tông đường kính lớn 180x350mm, hiệu dongcheng',null::numeric,null::numeric,null),
('NgocGiau','găng tay bhlđ ngắn 1 lớp',null::numeric,null::numeric,null),
('NgocGiau','đá cắt t41-355x3x25.4wa 30 pbf inox xanh',null::numeric,null::numeric,null),
('NgocGiau','mặt nạ hàn đội đầu',null::numeric,null::numeric,null),
('NgocGiau','máy mài cầm tay 1002a',null::numeric,null::numeric,null),
('NgocGiau','cọ lăn việt mỹ 21 cm',null::numeric,null::numeric,null),
('NgocGiau','màng công trình pe',null::numeric,null::numeric,null),
('NgocGiau','dầu nhờn ramax extra 20w50 sl 1l quart (1thùng 20 bình)',null::numeric,null::numeric,null),
('NgocGiau','dây bơm bùn 6m, phụ kiện của máy bơm bùn, hiệu: fuki, mới 100%',null::numeric,null::numeric,null),
('NgocGiau','máy uốn thép có bánh xe di chuyển hiệu tv kí hiệu gf25 , đủ phụ kiện',null::numeric,null::numeric,null),
('NgocGiau','thiết bị đo độ đường thẳng trên tường bằng tia laser dùng trong xây dựng, model: tyk5lp , hiệu toyoko',null::numeric,null::numeric,null),
('NgocGiau','tời điện treo, model:les-s230, (dạng hệ tời bánh răng đơn giản), sức tải 230kg, tskt 220v/1300w, 1 pha 50/60hz, hiệu super fuki',null::numeric,null::numeric,null),
('NgocGiau','bộ dụng cụ tolsen 15141 24 món',null::numeric,null::numeric,null),
('NgocGiau','dây đầm rung 35mm x 4m, phụ kiện của máy đầm rung loại cầm tay, hiệu: fuki, mới 100%',null::numeric,null::numeric,null),
('NgocGiau','ống ruột gà âm tường ø 25 (hdpe)',null::numeric,null::numeric,null),
('NgocGiau','bồn đứng thấp 2000 lít màu xanh dương (new)',null::numeric,null::numeric,null),
('NgocGiau','lưới xây tô 1x3m',null::numeric,null::numeric,null),
('NgocGiau','đinh thép 5p',null::numeric,null::numeric,null),
('NgocGiau','giàn giáo',null::numeric,null::numeric,null),
('NgocGiau','tôn xốp pu dày 0.5',null::numeric,null::numeric,null),
('NgocGiau','đinh vít tôn sắt 12#x1"',null::numeric,null::numeric,null),
('NgocGiau','vít đã ren bằng thép có vòng đệm vt50( 4.8mm*50mm)',null::numeric,null::numeric,null),
('NgocGiau','thép dây mạ kẽm 3.5mm',null::numeric,null::numeric,null),
('NgocGiau','máy mài cầm tay hoạt động bằng động cơ điện 1080',null::numeric,null::numeric,null),
('NgocGiau','máy đầm bàn loại cầm tay, model: zw-10, hiệu fuki, hoạt động bằng điện 220v-50hz, công suất: 2200w, mới 100%',null::numeric,null::numeric,null),
('NgocGiau','máy cắt kim loại đặt cố định hiệu daken, model: d-2800',null::numeric,null::numeric,null),
('NgocGiau','bồn nằm 500 lít màu xanh dương',null::numeric,null::numeric,null),
('NgocGiau','máy cắt sắt công nghiệp, model: gq50, công suất: 4kw, hiệu: fuki, điện 380v-50hz, mới 100%',null::numeric,null::numeric,null),
('NgocGiau','máy uốn sắt công nghiệp, model: gw50, công suất: 4kw, hiệu: fuki, điện 380v-50hz, mới 100%',null::numeric,null::numeric,null),
('NgocGiau','găng tay xk cn 12',null::numeric,null::numeric,null),
('NgocGiau','que hàn thép gemini gl52 d4.0 20kg/thùng',null::numeric,null::numeric,null),
('NgocGiau','dầu nhờn ciba super gear 140 gl 4l (1thùng 6 bình)',null::numeric,null::numeric,null),
('NgocGiau','máy cắt sắt thủy lực loại cầm tay, hiệu: fuki, model: rc20, công suất: 1100w, gồm động cơ điện 220v-50hz, hàng mới 100%',null::numeric,null::numeric,null),
('NgocGiau','máy đục bê tông cầm tay 8816',null::numeric,null::numeric,null),
('NgocGiau','máy đầm dùi cầm tay, model: zn-70, hiệu fuki, hoạt động bằng điện 220v-50hz, công suất:1500w, mới 100%',null::numeric,null::numeric,null),
('NgocGiau','máy đầm dùi loại cầm tay, model: zn-90, hiệu fuki, hoạt động bằng điện 220v-50hz, công suất: 2200w, mới 100%',null::numeric,null::numeric,null),
('NgocThanhNam','thép cây d10 cb500v',null::numeric,null::numeric,null),
('NgocThanhNam','thép cây d12 cb500v',null::numeric,null::numeric,null),
('NgocThanhNam','thép cây d16 cb500v',null::numeric,null::numeric,null),
('NgocThanhNam','thép cây d20 cb500v',null::numeric,null::numeric,null),
('NgocThanhNam','thép cây d25 cb500v',null::numeric,null::numeric,null),
('NgocThanhNam','thép cây d32 cb500v',null::numeric,null::numeric,null),
('NhanLuat','thép cuộn d6 cb240t',null::numeric,null::numeric,null),
('NhanLuat','thép cây d10 cb500v',null::numeric,null::numeric,null),
('NhanLuat','thép cây d12 cb500v',null::numeric,null::numeric,null),
('NhanLuat','thép cây d16 cb500v',null::numeric,null::numeric,null),
('NhanLuat','thép cây d20 cb500v',null::numeric,null::numeric,null),
('NhanLuat','thép cây d25 cb500v',null::numeric,null::numeric,null),
('NhanLuat','thép cây d28 cb500v',null::numeric,null::numeric,null),
('NhanLuat','thép cây d32 cb500v',null::numeric,null::numeric,null),
('NhatTien','thép cuộn d6 cb240t',null::numeric,null::numeric,null),
('NhatTien','thép cuộn d8 cb300v',null::numeric,null::numeric,null),
('NhatTien','thép cây d10 cb500v',null::numeric,null::numeric,null),
('NhatTien','thép cây d12 cb500v',null::numeric,null::numeric,null),
('NhatTien','thép cây d16 cb500v',null::numeric,null::numeric,null),
('NhatTien','thép cây d20 cb500v',null::numeric,null::numeric,null),
('NhatTien','thép cây d25 cb500v',null::numeric,null::numeric,null),
('NhatTien','thép cây d28 cb500v',null::numeric,null::numeric,null),
('PhuocViet','phụ gia bê tông chống thấm sika latex 25l',null::numeric,null::numeric,null),
('PhuocViet','vữa rót sikagrout 214-11',null::numeric,null::numeric,null),
('PhuocViet','chất ngăn nước sikaproof membrane',null::numeric,null::numeric,null),
('PhuocViet','sikadur 31cf',null::numeric,null::numeric,'Hoa don Dot 11 (00000813) ghi ten day du ''Chat ket dinh Sikadur-31 CF Normal (AB) (1,2kg/set)'' - cung ma san pham Sikadur-31CF da co, them lam alias (suy luan tu ma san pham trung khop, chua hoi rieng nguoi dung).'),
('PhuocViet','chất tẩy gỉ b05',null::numeric,null::numeric,null),
('PhuocViet','súng bơm keo hilti',null::numeric,null::numeric,null),
('PhuocViet','keo hilti hit-re 500 v4',null::numeric,null::numeric,null),
('PhuocViet','băng cản nước sika waterbar v-20 vn',null::numeric,null::numeric,null),
('PhuocViet','sikafloor 2 syntop 1 vn',null::numeric,null::numeric,null),
('PhuocViet','sika refit 2000',null::numeric,null::numeric,null),
('PhuocViet','lớp phủ sàn sikafloor chapdur grey 25kg',null::numeric,null::numeric,null),
('PhuocViet','ống đựng keo hit-cb 500',null::numeric,null::numeric,'Hóa đơn Đợt 15 (00000922) có dòng này nhưng PĐN 19/BĐMT và BBGN không có — người dùng chọn giữ đủ 4 dòng theo hóa đơn.'),
('Proco','chi tiết 8 (v-150x50x6, hàn râu thép d10), mknn',null::numeric,null::numeric,null),
('Proco','chi tiết 9 (v-340x150x4 hàn râu thép d10), mknn',null::numeric,null::numeric,null),
('Proco','chi tiết 10 (v-400x150x4, hàn râu thép d10), mknn',null::numeric,null::numeric,null),
('Proco','thép l-50x50x6',null::numeric,null::numeric,null),
('Proco','tấm grating loại 1',null::numeric,null::numeric,null),
('Proco','tấm grating loại 2',null::numeric,null::numeric,null),
('Proco','tấm grating loại 3',null::numeric,null::numeric,null),
('Proco','tấm grating loại 4',null::numeric,null::numeric,null),
('Proco','tấm grating loại 5',null::numeric,null::numeric,null),
('Proco','vận chuyển',null::numeric,null::numeric,null),
('QuangTung','container 20''dc (mới - làm kho)',null::numeric,null::numeric,null),
('QuangTung','container 20''vp (cũ, đã qua sử dụng - làm văn phòng)',null::numeric,null::numeric,null),
('QuangTung','phí vận chuyển, nâng hạ 02 container 20 feet',null::numeric,null::numeric,null),
('SieuViet','xe lu rung mikasa mrh-601ds (đã qua sử dụng)',null::numeric,null::numeric,null),
('SieuViet','dầu nhờn castrol hyspin aws68/209l',null::numeric,null::numeric,null),
('SieuViet','dầu nhờn castrol crb turbomax 20w50 ci4/209l',null::numeric,null::numeric,null),
('SieuViet','cước vận chuyển (hồ chí minh - sóc trăng)',null::numeric,null::numeric,null),
('SonKhangNguyen','bột bả nội thất cao cấp jotun putty interior premium 40kg',null::numeric,null::numeric,null),
('SonKhangNguyen','essence sơn lót chống kiềm easy primer 18l',null::numeric,null::numeric,null),
('SonKhangNguyen','sơn essence dễ lau chùi easy clean 18l (ral 9002)',null::numeric,null::numeric,null),
('SonPhucChau','bột bả ngoại thất nippon weatherbond skimcoat 40kg',null::numeric,null::numeric,null),
('SonPhucChau','sơn lót ngoại thất nippon weatherbond sealer 18l',null::numeric,null::numeric,null),
('SonPhucChau','sơn phủ ngoại thất nippon weatherbond 0597 jt 18l',null::numeric,null::numeric,null),
('SonPhucChau','sơn phủ ngoại thất nippon weatherbond t2994s 18l',null::numeric,null::numeric,null),
('SonPhucChau','bột bả nội thất nippon interior skimcoat 40kg',null::numeric,null::numeric,null),
('SonPhucChau','sơn lót nội thất nippon interior sealer 18l',null::numeric,null::numeric,null),
('SonPhucChau','sơn phủ nội thất nippon super easy wash ral9002 17l',null::numeric,null::numeric,null),
('SonPhucChau','cước vận chuyển từ kcn biên hòa 2 đi sóc trăng (tp cần thơ)',null::numeric,null::numeric,null),
('Song Hop Luc','lưới thép hàn hlc a6 (ø6 a 200 x 200)mm - s1: 8000 x 2400mm',null::numeric,null::numeric,null),
('Song Hop Luc','vận chuyển',null::numeric,null::numeric,null),
('SongThin','thép cuộn d6 cb240t',null::numeric,null::numeric,null),
('SongThin','thép cây d10 cb500v',null::numeric,null::numeric,null),
('SongThin','thép cây d12 cb500v',null::numeric,null::numeric,null),
('SongThin','thép cây d16 cb500v',null::numeric,null::numeric,null),
('SongThin','thép cây d20 cb500v',null::numeric,null::numeric,null),
('SongThin','thép cây d25 cb500v',null::numeric,null::numeric,null),
('SongThin','thép cây d32 cb500v',null::numeric,null::numeric,null),
('TamHoaPhat','thép hộp kẽm 50x50 dày 2mm dài 6m',null::numeric,null::numeric,null),
('TamHoaPhat','giàn giáo kẽm 1,7m có đầu dày 2mm, trọng lượng 12kg',null::numeric,null::numeric,null),
('TamHoaPhat','mâm giàn giáo mạ kẽm dùng cho giáo h 1,7m',null::numeric,null::numeric,null),
('TamHoaPhat','thép hộp kẽm 50x100 dày 2mm dài 6m',null::numeric,null::numeric,null),
('TamHoaPhat','ván fim 1220 x 2440 dày 18mm',null::numeric,null::numeric,null),
('TamHoaPhat','chéo giàn giáo kẽm 1,96m dày 1,0mm ốp bo chống gãy trọng lượng 1,7 - 1,8kg dùng cho giáo 1,7m',null::numeric,null::numeric,null),
('TamHoaPhat','ống tuýp kẽm d49 dày 1,8mm dài 6m',null::numeric,null::numeric,null),
('TamHoaPhat','ống tuýp kẽm d49 dày 2mm dài 6m',null::numeric,null::numeric,null),
('TamHoaPhat','thang giàn giáo mạ kẽm dùng cho giáo h 1,7m',null::numeric,null::numeric,null),
('TamHoaPhat','kích u34 x 500',null::numeric,null::numeric,null),
('TamHoaPhat','lưới bao che giàn giáo',null::numeric,null::numeric,null),
('TamHoaPhat','khóa cùm tĩnh d49',null::numeric,null::numeric,null),
('TamHoaPhat','côn thép d16',null::numeric,null::numeric,null),
('TamHoaPhat','chống nêm kẽm d49 dài 2m',null::numeric,null::numeric,null),
('TamHoaPhat','kích chân đế 34 x 500',null::numeric,null::numeric,null),
('TamHoaPhat','ty ren d16 dài 1m',null::numeric,null::numeric,null),
('TamHoaPhat','ống tuýp kẽm d42 dày 1,8mm dài 6m',null::numeric,null::numeric,null),
('TamHoaPhat','chống tăng kẽm 4m dày 2mm trọng lượng 11kg',null::numeric,null::numeric,null),
('TamHoaPhat','bát ren d16',null::numeric,null::numeric,null),
('TamHoaPhat','cùm xoay d42&49 giàn giáo',null::numeric,null::numeric,null),
('TamHoaPhat','ty ren d16 dài 3m',null::numeric,null::numeric,null),
('TamHoaPhat','ống tuýp kẽm d42 dày 1,8mm dài 2,5m',null::numeric,null::numeric,null),
('TamHoaPhat','bát chuồn d16',null::numeric,null::numeric,null),
('TamHoaPhat','kê sàn 20-25 v2',null::numeric,null::numeric,null),
('TamHoaPhat','con kê bê tông 35/40/45/50',null::numeric,null::numeric,null),
('TamHoaPhat','kê dầm 35-40',null::numeric,null::numeric,null),
('TamHoaPhat','kê thép sàn h8',null::numeric,null::numeric,null),
('TamHoaPhat','kê dầm 45-50',null::numeric,null::numeric,null),
('TamHoaPhat','kê sàn 20-25',null::numeric,null::numeric,null),
('TamHoaPhat','ống tuýp kẽm d42 dày 1,8mm dài 2m',null::numeric,null::numeric,null),
('TamHoaPhat','thép ống tuýp kẽm d49 dài 6m dày 1,5mm',null::numeric,null::numeric,null),
('TamHoaPhat','ty ren d17 dài 1m',null::numeric,null::numeric,null),
('TamHoaPhat','bát chuồn d17',null::numeric,null::numeric,null),
('TamHoaPhat','ống 6m bs1139 ( 48.3 x 3.2 x 6000mm)',null::numeric,null::numeric,null),
('TamHoaPhat','khoá cùm tĩnh bs1139',null::numeric,null::numeric,null),
('TamHoaPhat','khoá cùm xoay bs1139',null::numeric,null::numeric,null),
('TamHoaPhat','ống nối bs1139',null::numeric,null::numeric,null),
('TamHoaPhat','mâm 3m bs1139',null::numeric,null::numeric,null),
('TamHoaPhat','thang nhôm 6m',null::numeric,null::numeric,null),
('TamHoaPhat','thép hộp kẽm 50x50 dày 1,4mm dài 6m',null::numeric,null::numeric,null),
('TamHoaPhat','thép hộp kẽm 50x100 dày 1,8mm dài 6m',null::numeric,null::numeric,null),
('TamHoaPhat','ty ren d17 dài 2,5m',null::numeric,null::numeric,null),
('TamHoaPhat','chống nêm kẽm d49 dài 1,5m có đầu',null::numeric,null::numeric,null),
('TamHoaPhat','giằng nêm kẽm d42 dài 0,55m',null::numeric,null::numeric,null),
('TamHoaThepGiaCong','thép tấm',null::numeric,null::numeric,null),
('TamHoaThepGiaCong','thép tấm 6ly(2.0x6.0)',null::numeric,null::numeric,null),
('TamHoaThepGiaCong','thép tấm 12(1.5m*6.0m)',null::numeric,null::numeric,null),
('TamHoaThepGiaCong','thép hình i150x75',null::numeric,null::numeric,null),
('TamHoaThepGiaCong','thép hình i200 x 100',null::numeric,null::numeric,null),
('TamHoaThepGiaCong','thép hình i250x125',null::numeric,null::numeric,null),
('TamHoaThepGiaCong','thép hình h125x125',null::numeric,null::numeric,null),
('TamHoaThepGiaCong','thép tấm 8ly(2.0x6.0)',null::numeric,null::numeric,null),
('TamHoaThepGiaCong','thép lá mạ kẽm',null::numeric,null::numeric,null),
('TanHiep','gạch lát 400x400 đỏ (viglacera a1 hạ long)',null::numeric,null::numeric,null),
('TanPhat','cáp đồng trần c240',null::numeric,null::numeric,null),
('TanPhat','vận chuyển',null::numeric,null::numeric,null),
('TienAnh','con kê bê tông v3 - 25/30',null::numeric,null::numeric,null),
('TienAnh','con kê bê tông đn 35/40/45/50',null::numeric,null::numeric,null),
('TienAnh','con kê bê tông h7 - 70',null::numeric,null::numeric,null),
('TienAnh','con kê bê tông h8 - 80',null::numeric,null::numeric,null),
('TienAnh','phí vận chuyển',null::numeric,null::numeric,null),
('TruongThinh','tấm prodecksd mạ kẽm 75-200-600 dày 1.27mm bmt',515000::numeric,10.0::numeric,null),
('TruongThinh','bịt đầu h75',5000::numeric,10.0::numeric,null),
('TruongThinh','đinh hàn d16x110',7900::numeric,8.0::numeric,'Đợt 3 (hóa đơn 1C26TTT-00000115, 08/09/2026): 12.000 bộ x 7.900 = 94.800.000, VAT 8%. Đơn giá thanh toán thực tế theo hóa đơn = 7.900 (không nhân hệ số 1,1). Giá 8.690 (=1,1 x 7.900) chỉ dùng trong backfill cũ từ sheet GTTH Đợt 1, nay thay bằng giá hóa đơn.'),
('TruongThinh','chi phí phát sinh do thay đổi phương án vận chuyển',23000000::numeric,8.0::numeric,'Đợt 1: 2 chuyến (HĐ 1C26TTT-00000080), 100% Tư vấn.'),
('TueLam','ống hdpe 25 x 2.0 pn12.5',null::numeric,null::numeric,null),
('TueLam','tee 25 hdpe vặn răng',null::numeric,null::numeric,null),
('TueLam','van pp 2 đầu rắc co 25 x 25 hdpe',null::numeric,null::numeric,null),
('TueLam','đồng hồ nước dn20',null::numeric,null::numeric,null),
('TueLam','tee 40-25 hdpe vặn răng',null::numeric,null::numeric,null),
('TueLam','khâu răng ngoài 25 x 3/4" hdpe vặn răng',null::numeric,null::numeric,null),
('TueLam','nối 25 hdpe vặn răng',null::numeric,null::numeric,null),
('TueLam','ống nhựa pvc lưới dẻo 25mm x 50m (14.0kg) hs',null::numeric,null::numeric,null),
('TueLam','co 90 25 hdpe pn16',null::numeric,null::numeric,null),
('TueLam','keo dán ống 500gr bm',null::numeric,null::numeric,null),
('TueLam','co sừng 110',null::numeric,null::numeric,null),
('TueLam','co sừng 160',null::numeric,null::numeric,null),
('TueLam','co sừng 200',null::numeric,null::numeric,null),
('TueLam','co sừng 90',null::numeric,null::numeric,null),
('TueLam','co sừng 60',null::numeric,null::numeric,null),
('VinaSteel','thép v65x65x6lyx6m (mạ kẽm nhúng nóng)',null::numeric,null::numeric,null),
('VinaSteel','thép tấm 8ly (mạ kẽm nhúng nóng)',null::numeric,null::numeric,null),
('VinaSteel','thép gân d10x11.7m (mạ kẽm nhúng nóng)',null::numeric,null::numeric,null),
('VinaSteel','thép gân d12x11.7m (mạ kẽm nhúng nóng)',null::numeric,null::numeric,null),
('VinaSteel','thép v50x50x6lyx6m (mạ kẽm nhúng nóng)',null::numeric,null::numeric,null),
('VinaSteel','thép tấm 20ly (mạ kẽm nhúng nóng)',null::numeric,null::numeric,null),
('VinaSteel','thép v90x90x7lyx6m (mạ kẽm nhúng nóng)',null::numeric,null::numeric,null),
('VinaSteel','thép tấm 4ly (mạ kẽm nhúng nóng)',null::numeric,null::numeric,null),
('VinaSteel','thép tấm 5ly (mạ kẽm nhúng nóng)',null::numeric,null::numeric,null),
('VinaSteel','thép tấm 6ly (mạ kẽm nhúng nóng)',null::numeric,null::numeric,null),
('VinaSteel','thép tấm 10ly (mạ kẽm nhúng nóng)',null::numeric,null::numeric,null),
('VinaSteel','thép 14mm cb300v (j)',null::numeric,null::numeric,null),
('VinaSteel','thép 18mm cb300v (j)',null::numeric,null::numeric,null),
('VinaSteel','thép tấm (mạ kẽm nhúng nóng)',null::numeric,null::numeric,'Mat hang moi tu Dot 4 (nguoi dung xac nhan 2026-09-08) - khac voi ''Thep tam Nly'' vi hoa don khong ghi do day cu the.'),
('VinaSteel','thép u120x6m (mạ kẽm nhúng nóng)',null::numeric,null::numeric,'Mat hang moi tu Dot 4 (nguoi dung xac nhan 2026-09-08) - thep hinh U, khac cac loai V/tam da co.'),
('VinaSteel','thép tấm gia công theo yêu cầu (mạ kẽm nhúng nóng)',null::numeric,null::numeric,'Mat hang moi tu Dot 4 (nguoi dung xac nhan 2026-09-08).'),
('VinaSteel','thép tấm 12ly (mạ kẽm nhúng nóng)',null::numeric,null::numeric,'Mat hang moi tu Dot 6 (nguoi dung xac nhan 2026-10-13).'),
('VinaSteel','thép tấm 25ly (mạ kẽm nhúng nóng)',null::numeric,null::numeric,'Mat hang moi tu Dot 6 (nguoi dung xac nhan 2026-10-13).'),
('VinaSteel','thép tấm gân 8ly (mạ kẽm nhúng nóng)',null::numeric,null::numeric,null),
('VinaSteel','thép tấm 16ly (mạ kẽm nhúng nóng)',null::numeric,null::numeric,null),
('VinaSteel','thép thanh tròn các loại (mạ kẽm nhúng nóng)',null::numeric,null::numeric,null),
('VinaSteel','thép tấm 2ly (mạ kẽm nhúng nóng)',null::numeric,null::numeric,null),
('VinaSteel','thép v50x50x3lyx6m (mạ kẽm nhúng nóng)',null::numeric,null::numeric,null)
) v(code, mkey, price, vat, note)
join public.suppliers s on s.code = v.code
join public.materials m on lower(regexp_replace(btrim(m.name), '\s+', ' ', 'g')) = v.mkey
on conflict (supplier_id, material_id) do update set unit_price = excluded.unit_price, vat_rate = excluded.vat_rate, note = excluded.note;
commit;
select (select count(*) from public.suppliers) as so_ncc, (select count(*) from public.materials) as so_vat_tu, (select count(*) from public.supplier_materials) as so_lien_ket;

-- ===== supabase/deploy/update-07-don-dat-hang.sql =====
-- Cập nhật đợt 7 (2026-11-28): đơn đặt hàng (chỉ cấu trúc, không nạp đơn cũ). Dán vào Supabase SQL Editor và bấm Run. Chạy lại nhiều lần vẫn an toàn.

-- Đơn đặt hàng (US5, FR-016, FR-017, FR-008). Mỗi đơn cho một NCC, có thể gắn một phiếu đề nghị.
-- Chỉ thêm/sửa qua hàm RPC để lưu đầu đơn và dòng trong một transaction và cập nhật trạng thái phiếu.

do $$ begin
  create type public.po_status as enum ('open', 'received', 'cancelled');
exception when duplicate_object then null; end $$;

create table if not exists public.purchase_orders (
  id uuid primary key default gen_random_uuid(),
  po_no text not null unique,
  po_seq int,
  order_date date not null default current_date,
  expected_date date,
  company_id uuid not null references public.companies(id),
  request_id uuid references public.requests(id),
  supplier_id uuid not null references public.suppliers(id),
  note text not null default '',
  status public.po_status not null default 'open',
  -- thông tin in đơn (đợt, số HĐNT, nơi giao, người nhận…), lưu lại để lần sau tự điền
  print_info jsonb not null default '{}',
  legacy_key text unique,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid() references public.profiles(id),
  cancelled_at timestamptz,
  cancelled_by uuid references public.profiles(id)
);
create index if not exists purchase_orders_request on public.purchase_orders (request_id);
create index if not exists purchase_orders_supplier on public.purchase_orders (supplier_id);

create table if not exists public.purchase_order_lines (
  id uuid primary key default gen_random_uuid(),
  po_id uuid not null references public.purchase_orders(id) on delete cascade,
  line_no int not null,
  request_line_id uuid references public.request_lines(id),
  material_id uuid references public.materials(id),
  name text not null,
  unit text not null default '',
  qty_ordered numeric not null check (qty_ordered > 0),
  qty_received numeric not null default 0 check (qty_received >= 0),
  unit_price numeric check (unit_price is null or unit_price >= 0),
  note text not null default '',
  unique (po_id, line_no)
);
create index if not exists po_lines_request_line on public.purchase_order_lines (request_line_id);

drop trigger if exists purchase_orders_audit on public.purchase_orders;
create trigger purchase_orders_audit after insert or update or delete on public.purchase_orders
  for each row execute function public.audit_row();

-- Đọc: người xem mọi công ty, hoặc đơn thuộc công ty mình. Ghi: chỉ qua hàm RPC bên dưới.
alter table public.purchase_orders enable row level security;
alter table public.purchase_order_lines enable row level security;
drop policy if exists po_read on public.purchase_orders;
create policy po_read on public.purchase_orders for select to authenticated
  using (public.auth_sees_all() or company_id = public.auth_company());
drop policy if exists po_lines_read on public.purchase_order_lines;
create policy po_lines_read on public.purchase_order_lines for select to authenticated
  using (exists (select 1 from public.purchase_orders o where o.id = po_id));

-- Số lượng đã đặt / đã nhận theo dòng phiếu (đơn chưa huỷ)
create or replace view public.request_line_progress with (security_invoker = true) as
select l.id as request_line_id, l.request_id,
  coalesce(sum(pl.qty_ordered) filter (where o.status <> 'cancelled'), 0) as qty_ordered,
  coalesce(sum(pl.qty_received) filter (where o.status <> 'cancelled'), 0) as qty_received
from public.request_lines l
left join public.purchase_order_lines pl on pl.request_line_id = l.id
left join public.purchase_orders o on o.id = pl.po_id
group by l.id, l.request_id;

-- Cập nhật trạng thái phiếu theo đơn (FR-008): approved → ordered → delivered. Không tự hạ Đã giao đủ.
create or replace function public.refresh_request_order_status(p_request uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r requests; has_po boolean; all_received boolean;
begin
  if p_request is null then return; end if;
  select * into r from requests where id = p_request for update;
  if not found or r.status not in ('approved', 'ordered') then return; end if;
  select exists (select 1 from purchase_orders where request_id = p_request and status <> 'cancelled') into has_po;
  -- đủ hàng khi mọi dòng có số duyệt (hoặc đề nghị) đều đã nhận đủ
  select bool_and(coalesce(p.qty_received, 0) >= coalesce(l.qty_approved, l.qty_requested, 0))
    into all_received
  from request_lines l left join request_line_progress p on p.request_line_id = l.id
  where l.request_id = p_request and coalesce(l.qty_approved, l.qty_requested, 0) > 0;
  update requests set status = case
      when has_po and coalesce(all_received, false) then 'delivered'
      when has_po then 'ordered'
      else 'approved' end::request_status
  where id = p_request;
end $$;

-- Lưu đơn (thêm mới khi p->>'id' rỗng). p: {id, po_no, order_date, expected_date, request_id, company_id,
-- supplier_id, note, over_confirmed, lines:[{request_line_id, material_id, name, unit, qty_ordered, note}]}
create or replace function public.save_purchase_order(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := nullif(p->>'id', '')::uuid;
  v_req requests;
  v_company uuid;
  v_old purchase_orders;
  v_no text := nullif(btrim(p->>'po_no'), '');
  v_seq int;
  l jsonb;
  i int := 0;
begin
  if nullif(p->>'request_id', '') is not null then
    select * into v_req from requests where id = (p->>'request_id')::uuid;
    if not found then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
    if v_req.status not in ('approved', 'ordered', 'delivered') then
      raise exception 'PO_REQUEST_NOT_APPROVED' using errcode = 'P0001';
    end if;
    v_company := v_req.company_id;
  else
    v_company := nullif(p->>'company_id', '')::uuid;
  end if;
  if v_company is null or not can_write_company(v_company) then
    raise exception 'NOT_ALLOWED' using errcode = '42501';
  end if;
  if nullif(p->>'supplier_id', '') is null then raise exception 'VALIDATION' using errcode = 'P0001'; end if;
  if jsonb_array_length(coalesce(p->'lines', '[]')) = 0 then raise exception 'VALIDATION' using errcode = 'P0001'; end if;

  if v_id is not null then
    select * into v_old from purchase_orders where id = v_id for update;
    if not found or not can_write_company(v_old.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
    if v_old.status = 'cancelled' then raise exception 'PO_CANCELLED' using errcode = 'P0001'; end if;
  end if;

  -- số đơn tự tăng ĐH-0001 khi để trống
  perform pg_advisory_xact_lock(hashtext('purchase_orders_no'));
  if v_no is null then
    if v_old.id is not null then v_no := v_old.po_no; v_seq := v_old.po_seq;
    else
      select coalesce(max(po_seq), 0) + 1 into v_seq from purchase_orders;
      v_no := 'ĐH-' || lpad(v_seq::text, 4, '0');
    end if;
  else
    v_seq := nullif(substring(v_no from '^ĐH-(\d+)$'), '')::int;
  end if;
  if exists (select 1 from purchase_orders where po_no = v_no and id is distinct from v_id) then
    raise exception 'PO_DUPLICATE_NO' using errcode = 'P0001';
  end if;

  if v_id is null then
    insert into purchase_orders (po_no, po_seq, order_date, expected_date, company_id, request_id, supplier_id, note)
    values (v_no, v_seq, coalesce(nullif(p->>'order_date', '')::date, current_date), nullif(p->>'expected_date', '')::date,
      v_company, v_req.id, (p->>'supplier_id')::uuid, coalesce(p->>'note', ''))
    returning id into v_id;
  else
    update purchase_orders set po_no = v_no, po_seq = v_seq,
      order_date = coalesce(nullif(p->>'order_date', '')::date, order_date),
      expected_date = nullif(p->>'expected_date', '')::date,
      supplier_id = (p->>'supplier_id')::uuid, note = coalesce(p->>'note', '')
    where id = v_id;
  end if;

  -- giữ số đã nhận của dòng cũ theo dòng phiếu / tên vật tư
  create temp table if not exists _po_old_recv (request_line_id uuid, name text, qty numeric) on commit drop;
  delete from _po_old_recv;
  insert into _po_old_recv select request_line_id, lower(name), qty_received from purchase_order_lines where po_id = v_id;
  delete from purchase_order_lines where po_id = v_id;
  for l in select * from jsonb_array_elements(p->'lines') loop
    i := i + 1;
    if nullif(btrim(l->>'name'), '') is null or coalesce((l->>'qty_ordered')::numeric, 0) <= 0 then
      raise exception 'VALIDATION' using errcode = 'P0001';
    end if;
    if nullif(l->>'request_line_id', '') is not null and not exists (
      select 1 from request_lines where id = (l->>'request_line_id')::uuid and request_id = v_req.id) then
      raise exception 'VALIDATION' using errcode = 'P0001';
    end if;
    insert into purchase_order_lines (po_id, line_no, request_line_id, material_id, name, unit, qty_ordered, qty_received, unit_price, note)
    values (v_id, i, nullif(l->>'request_line_id', '')::uuid, nullif(l->>'material_id', '')::uuid, btrim(l->>'name'),
      coalesce(l->>'unit', ''), (l->>'qty_ordered')::numeric,
      coalesce((select o.qty from _po_old_recv o where o.request_line_id is not distinct from nullif(l->>'request_line_id', '')::uuid
        and o.name = lower(btrim(l->>'name')) limit 1), 0),
      nullif(l->>'unit_price', '')::numeric, coalesce(l->>'note', ''));
  end loop;

  -- đặt vượt số duyệt phải được xác nhận (FR-017)
  if not coalesce((p->>'over_confirmed')::boolean, false) and exists (
    select 1 from request_line_progress pr join request_lines rl on rl.id = pr.request_line_id
    where rl.request_id = v_req.id and pr.qty_ordered > coalesce(rl.qty_approved, rl.qty_requested, 0)
      and coalesce(rl.qty_approved, rl.qty_requested) is not null) then
    raise exception 'PO_OVER_ORDERED' using errcode = 'P0001';
  end if;

  perform refresh_request_order_status(v_req.id);
  if v_old.request_id is distinct from v_req.id then perform refresh_request_order_status(v_old.request_id); end if;
  return v_id;
end $$;

-- Ghi số đã nhận theo dòng (nhập tay ở v1, sau này lấy từ nhập kho). p_lines: [{id, qty_received}]
create or replace function public.receive_purchase_order(p_id uuid, p_lines jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare o purchase_orders; l jsonb;
begin
  select * into o from purchase_orders where id = p_id for update;
  if not found or not can_write_company(o.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if o.status = 'cancelled' then raise exception 'PO_CANCELLED' using errcode = 'P0001'; end if;
  for l in select * from jsonb_array_elements(p_lines) loop
    if coalesce((l->>'qty_received')::numeric, 0) < 0 then raise exception 'VALIDATION' using errcode = 'P0001'; end if;
    update purchase_order_lines set qty_received = coalesce((l->>'qty_received')::numeric, 0)
    where id = (l->>'id')::uuid and po_id = p_id;
  end loop;
  update purchase_orders set status = case
      when not exists (select 1 from purchase_order_lines where po_id = p_id and qty_received < qty_ordered) then 'received'
      else 'open' end::po_status
  where id = p_id;
  perform refresh_request_order_status(o.request_id);
end $$;

create or replace function public.cancel_purchase_order(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare o purchase_orders;
begin
  select * into o from purchase_orders where id = p_id for update;
  if not found or not can_write_company(o.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  update purchase_orders set status = 'cancelled', cancelled_at = now(), cancelled_by = auth.uid() where id = p_id;
  perform refresh_request_order_status(o.request_id);
end $$;

-- Lưu thông tin in đơn để lần sau tự điền (số HĐNT dùng lại cho các đơn sau của cùng NCC)
create or replace function public.save_po_print_info(p_id uuid, p_info jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare o purchase_orders;
begin
  select * into o from purchase_orders where id = p_id;
  if not found or not can_write_company(o.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  update purchase_orders set print_info = coalesce(p_info, '{}') where id = p_id;
end $$;

revoke all on function public.refresh_request_order_status(uuid) from public;
grant execute on function public.save_purchase_order(jsonb), public.receive_purchase_order(uuid, jsonb),
  public.cancel_purchase_order(uuid), public.save_po_print_info(uuid, jsonb) to authenticated;

-- ===== supabase/deploy/update-09-quan-ly-vat-tu.sql =====
-- Cập nhật đợt 9 (2026-11-28): quản lý vật tư, thêm thông tin liên hệ NCC, xoá và mở lại đơn đặt hàng. Dán vào Supabase SQL Editor và bấm Run. Chạy lại nhiều lần vẫn an toàn.

-- Quản lý vật tư: thêm thông tin liên hệ cho nhà cung cấp, cho xoá đơn đặt hàng chưa nhận hàng.
-- Danh mục vật tư / NCC vẫn chỉ quản trị được sửa (policy *_admin có sẵn).

alter table public.suppliers add column if not exists address text not null default '';
alter table public.suppliers add column if not exists phone text not null default '';
alter table public.suppliers add column if not exists email text not null default '';
alter table public.suppliers add column if not exists contact_name text not null default '';
-- số hợp đồng nguyên tắc, tự điền khi in đơn đặt hàng
alter table public.suppliers add column if not exists contract_no text not null default '';
alter table public.suppliers add column if not exists bank_account text not null default '';
alter table public.suppliers add column if not exists note text not null default '';

-- Xoá hẳn đơn: chỉ khi chưa nhận hàng (đơn đã nhận thì huỷ để còn lưu vết)
create or replace function public.delete_purchase_order(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare o purchase_orders;
begin
  select * into o from purchase_orders where id = p_id for update;
  if not found or not can_write_company(o.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if o.status <> 'cancelled' and exists (select 1 from purchase_order_lines where po_id = p_id and qty_received > 0) then
    raise exception 'PO_HAS_RECEIPTS' using errcode = 'P0001';
  end if;
  delete from purchase_orders where id = p_id;
  perform refresh_request_order_status(o.request_id);
end $$;

-- Mở lại đơn đã huỷ
create or replace function public.reopen_purchase_order(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare o purchase_orders;
begin
  select * into o from purchase_orders where id = p_id for update;
  if not found or not can_write_company(o.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if o.status <> 'cancelled' then return; end if;
  update purchase_orders set cancelled_at = null, cancelled_by = null, status = case
      when not exists (select 1 from purchase_order_lines where po_id = p_id and qty_received < qty_ordered) then 'received'
      else 'open' end::po_status
  where id = p_id;
  perform refresh_request_order_status(o.request_id);
end $$;

grant execute on function public.delete_purchase_order(uuid), public.reopen_purchase_order(uuid) to authenticated;

-- ===== supabase/deploy/update-10-giay-vao-cong-cap-cho.sql =====
-- Cập nhật đợt 10 (2026-11-28): Giấy vào cổng, mỗi dòng vật tư chọn công ty nhận và xe. Dán vào Supabase SQL Editor và bấm Run. Chạy lại nhiều lần vẫn an toàn.

-- Giấy vào cổng: một giấy có nhiều dòng vật tư, mỗi dòng có thể cấp cho một công ty khác nhau và đi trên một xe.
-- Ghi chú in ra theo mẫu "Cấp BĐVĐ xe 67C-122.98" (ứng dụng tự ghép, vẫn sửa tay được).

alter table public.gate_pass_items add column if not exists receiver_company_id uuid references public.companies(id);
alter table public.gate_pass_items add column if not exists plate_no text not null default '';

-- Lưu giấy (thêm mới khi p->>'id' rỗng). Khoá JSON trùng tên cột; thêm items:[{name, register_no, item_type, unit,
-- qty, remark, receiver_company_id, plate_no}], vehicles:[{plate_no, vehicle_type, is_crane, driver_name, driver_id_number, driver_address,
-- driver_phone, driver_company}]. Sửa giấy CĐT không đồng ý thì giấy quay về Nháp.
create or replace function public.save_gate_pass(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := nullif(p->>'id', '')::uuid;
  v_company uuid := nullif(p->>'company_id', '')::uuid;
  v_old gate_passes;
  v_no text := nullif(btrim(p->>'pass_no'), '');
  v_ctr text := coalesce(nullif(btrim(p->>'ctr_code'), ''), 'BDCC');
  v_seq int;
  v_from date := coalesce(nullif(p->>'bring_in_from', '')::date, current_date);
  v_to date := coalesce(nullif(p->>'bring_in_to', '')::date, nullif(p->>'bring_in_from', '')::date, current_date);
  v_req date := coalesce(nullif(p->>'request_date', '')::date, current_date);
  l jsonb;
  i int;
begin
  if v_id is not null then
    select * into v_old from gate_passes where id = v_id for update;
    if not found or not can_write_company(v_old.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
    if v_old.status not in ('draft', 'rejected') then raise exception 'GP_NOT_EDITABLE' using errcode = 'P0001'; end if;
    v_company := coalesce(v_company, v_old.company_id);
  end if;
  if v_company is null or not can_write_company(v_company) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if v_to < v_from then raise exception 'GP_BAD_DATES' using errcode = 'P0001'; end if;
  if jsonb_array_length(coalesce(p->'items', '[]')) = 0 then raise exception 'GP_EMPTY' using errcode = 'P0001'; end if;

  -- số giấy tự tăng theo mẫu 0001.MAT.BDCC.LP1PP.yyyymmdd (ngày mang vào) khi để trống
  perform pg_advisory_xact_lock(hashtext('gate_passes_no'));
  if v_no is null then
    v_seq := v_old.pass_seq;
    if v_seq is null then select coalesce(max(pass_seq), 0) + 1 into v_seq from gate_passes; end if;
    v_no := lpad(v_seq::text, 4, '0') || '.MAT.' || v_ctr || '.LP1PP.' || to_char(v_from, 'YYYYMMDD');
  else
    v_seq := coalesce(nullif(substring(v_no from '^(\d+)\.MAT\.'), '')::int, v_old.pass_seq);
  end if;
  if exists (select 1 from gate_passes where pass_no = v_no and id is distinct from v_id) then
    raise exception 'GP_DUPLICATE_NO' using errcode = 'P0001';
  end if;

  if v_id is null then
    insert into gate_passes (pass_no, pass_seq, company_id) values (v_no, v_seq, v_company) returning id into v_id;
  end if;
  update gate_passes set
    pass_no = v_no, pass_seq = v_seq, ctr_code = v_ctr, company_id = v_company,
    supplier_id = nullif(p->>'supplier_id', '')::uuid,
    request_date = v_req,
    contractor_name = coalesce(btrim(p->>'contractor_name'), ''),
    package_name = coalesce(btrim(p->>'package_name'), ''),
    requester_name = coalesce(btrim(p->>'requester_name'), ''),
    requester_position = coalesce(btrim(p->>'requester_position'), ''),
    requester_phone = coalesce(btrim(p->>'requester_phone'), ''),
    transport_means = coalesce(btrim(p->>'transport_means'), ''),
    bring_in_from = v_from, bring_in_to = v_to,
    bring_in_time = coalesce(btrim(p->>'bring_in_time'), ''),
    gate = coalesce(btrim(p->>'gate'), ''),
    visit_purpose = coalesce(btrim(p->>'visit_purpose'), ''),
    visitor_requester_name = coalesce(btrim(p->>'visitor_requester_name'), ''),
    visitor_requester_position = coalesce(btrim(p->>'visitor_requester_position'), ''),
    visitor_requester_company = coalesce(btrim(p->>'visitor_requester_company'), ''),
    visitor_requester_phone = coalesce(btrim(p->>'visitor_requester_phone'), ''),
    note = coalesce(btrim(p->>'note'), ''),
    status = 'draft', decided_at = null, decided_by = null
  where id = v_id;

  -- danh sách vật tư và xe được ghi lại toàn bộ mỗi lần lưu
  delete from gate_pass_items where pass_id = v_id;
  delete from gate_pass_vehicles where pass_id = v_id;
  i := 0;
  for l in select * from jsonb_array_elements(coalesce(p->'items', '[]')) loop
    if nullif(btrim(l->>'name'), '') is null then raise exception 'VALIDATION' using errcode = 'P0001'; end if;
    i := i + 1;
    insert into gate_pass_items (pass_id, line_no, name, register_no, item_type, unit, qty, remark, receiver_company_id, plate_no)
    values (v_id, i, btrim(l->>'name'), coalesce(btrim(l->>'register_no'), ''), coalesce(btrim(l->>'item_type'), ''),
            coalesce(btrim(l->>'unit'), ''), nullif(l->>'qty', '')::numeric, coalesce(btrim(l->>'remark'), ''),
            nullif(l->>'receiver_company_id', '')::uuid, upper(coalesce(btrim(l->>'plate_no'), '')));
  end loop;
  i := 0;
  for l in select * from jsonb_array_elements(coalesce(p->'vehicles', '[]')) loop
    if nullif(btrim(l->>'plate_no'), '') is null then raise exception 'VALIDATION' using errcode = 'P0001'; end if;
    i := i + 1;
    insert into gate_pass_vehicles (pass_id, line_no, plate_no, vehicle_type, is_crane, driver_name, driver_id_number,
                                    driver_address, driver_phone, driver_company)
    values (v_id, i, upper(regexp_replace(btrim(l->>'plate_no'), '\s+', ' ', 'g')), coalesce(btrim(l->>'vehicle_type'), ''),
            coalesce((l->>'is_crane')::boolean, false), coalesce(btrim(l->>'driver_name'), ''),
            coalesce(btrim(l->>'driver_id_number'), ''), coalesce(btrim(l->>'driver_address'), ''),
            coalesce(btrim(l->>'driver_phone'), ''), coalesce(btrim(l->>'driver_company'), ''));
  end loop;
  return v_id;
end $$;

grant execute on function public.save_gate_pass(jsonb) to authenticated;

-- ===== supabase/deploy/update-11-nguoi-nhan-noi-giao.sql =====
-- Cập nhật đợt 11 (2026-11-28): danh sách người nhận hàng, địa điểm giao hàng cho phiếu đề nghị. Dán vào Supabase SQL Editor và bấm Run. Chạy lại nhiều lần vẫn an toàn.

-- Danh sách người nhận hàng và địa điểm giao hàng do quản trị cấu hình, chọn khi lập phiếu đề nghị.
-- company_id rỗng: dùng cho mọi công ty; có công ty: chỉ hiện cho phiếu của công ty đó.

do $$ begin
  create type public.delivery_option_kind as enum ('receiver', 'place');
exception when duplicate_object then null; end $$;

create table if not exists public.delivery_options (
  id uuid primary key default gen_random_uuid(),
  kind public.delivery_option_kind not null,
  value text not null check (btrim(value) <> ''),
  company_id uuid references public.companies(id) on delete cascade,
  -- mặc định: tự chọn sẵn khi lập phiếu mới
  is_default boolean not null default false,
  is_active boolean not null default true,
  sort_order int not null default 0,
  created_at timestamptz not null default now()
);
create unique index if not exists delivery_options_uniq
  on public.delivery_options (kind, coalesce(company_id, '00000000-0000-0000-0000-000000000000'::uuid), lower(btrim(value)));

alter table public.delivery_options enable row level security;
drop policy if exists delivery_options_read on public.delivery_options;
create policy delivery_options_read on public.delivery_options for select to authenticated using (true);
drop policy if exists delivery_options_admin on public.delivery_options;
create policy delivery_options_admin on public.delivery_options for all to authenticated
  using (public.has_role('admin')) with check (public.has_role('admin'));

-- giá trị ban đầu lấy theo mặc định đang dùng khi in đơn đặt hàng; quản trị sửa lại trong Quản trị > Danh mục
insert into public.delivery_options (kind, value, is_default)
select 'place', 'Ấp Thạnh Đức, xã Đại Ngãi, thành phố Cần Thơ', true
where not exists (select 1 from public.delivery_options where kind = 'place');
insert into public.delivery_options (kind, value, is_default)
select 'receiver', 'Trương Minh Thưởng - 0859000544', true
where not exists (select 1 from public.delivery_options where kind = 'receiver');

-- ===== supabase/deploy/update-12-phan-quyen.sql =====
-- Cập nhật đợt 12 (2026-11-28): Phân quyền theo tính năng và Quản lý người dùng tách riêng. Dán vào Supabase SQL Editor và bấm Run. Chạy lại nhiều lần vẫn an toàn.
-- Người dùng hiện có giữ nguyên quyền: Lập phiếu, Duyệt, Chỉ xem, Quản trị trở thành 4 vai trò mặc định trong Quản trị > Phân quyền.

-- Phân quyền theo tính năng (Phân quyền) và quản lý người dùng tách riêng (Quản lý người dùng).
-- Mỗi vai trò là một danh sách quyền. profiles.roles vẫn chứa mã vai trò nên người dùng cũ giữ nguyên quyền:
--   viewer = Chỉ xem, requester = Lập phiếu, approver = Duyệt, admin = Quản trị (luôn có mọi quyền, không sửa được).
-- Chạy lại nhiều lần vẫn an toàn.

-- ---------- danh mục quyền ----------
create table if not exists public.app_permissions (
  code text primary key,
  feature text not null,
  label text not null,
  sort_order int not null default 0
);

insert into public.app_permissions (code, feature, label, sort_order) values
  ('requests.view',       'Phiếu đề nghị',   'Xem phiếu đề nghị', 10),
  ('requests.write',      'Phiếu đề nghị',   'Lập, sửa, nộp, huỷ phiếu và đính kèm hồ sơ', 11),
  ('requests.approve',    'Phiếu đề nghị',   'Duyệt phiếu (được chọn làm người duyệt, có tab Chờ tôi duyệt)', 12),
  ('po.view',             'Đơn đặt hàng',    'Xem đơn đặt hàng', 20),
  ('po.write',            'Đơn đặt hàng',    'Lập, sửa, nhận hàng, huỷ, xoá đơn', 21),
  ('materials.view',      'Vật tư và NCC',   'Xem vật tư, nhà cung cấp, bảng giá', 30),
  ('materials.write',     'Vật tư và NCC',   'Thêm, sửa, xoá vật tư, nhà cung cấp, bảng giá', 31),
  ('gate.view',           'Giấy vào cổng',   'Xem giấy vào cổng', 40),
  ('gate.write',          'Giấy vào cổng',   'Lập, sửa, nộp, ghi kết quả, huỷ giấy', 41),
  ('scope.all_companies', 'Phạm vi dữ liệu', 'Xem và lập chứng từ cho mọi công ty (không chỉ công ty của mình)', 50),
  ('admin.users',         'Quản trị',        'Quản lý người dùng: tạo, sửa, khoá, đặt lại mật khẩu', 60),
  ('admin.roles',         'Quản trị',        'Phân quyền: tạo và sửa vai trò', 61),
  ('admin.workflows',     'Quản trị',        'Sửa quy trình duyệt', 62),
  ('admin.catalog',       'Quản trị',        'Sửa danh mục chung (công ty, đơn vị, hạng mục)', 63)
on conflict (code) do update set feature = excluded.feature, label = excluded.label, sort_order = excluded.sort_order;

-- ---------- vai trò ----------
create table if not exists public.app_roles (
  code text primary key check (code ~ '^[a-z][a-z0-9_]{1,39}$'),
  name text not null check (btrim(name) <> ''),
  description text not null default '',
  permissions text[] not null default '{}',
  is_system boolean not null default false,
  sort_order int not null default 100,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- 4 vai trò cũ, quyền tương đương cách app đang chạy (chỉ thêm khi chưa có, không ghi đè vai trò đã chỉnh)
insert into public.app_roles (code, name, description, permissions, is_system, sort_order) values
  ('admin', 'Quản trị', 'Toàn quyền, không giới hạn công ty', '{}', true, 1),
  ('requester', 'Lập phiếu', 'Lập phiếu đề nghị, đơn đặt hàng, giấy vào cổng của công ty mình',
   '{requests.view,requests.write,po.view,po.write,materials.view,gate.view,gate.write}', true, 2),
  ('approver', 'Duyệt', 'Duyệt phiếu đề nghị theo quy trình',
   '{requests.view,requests.approve,po.view,materials.view,gate.view}', true, 3),
  ('viewer', 'Chỉ xem', 'Xem mọi mục, không sửa',
   '{requests.view,po.view,materials.view,gate.view}', true, 4)
on conflict (code) do nothing;

-- quyền của vai trò phải có trong danh mục; vai trò Quản trị không sửa quyền được
create or replace function public.app_roles_guard() returns trigger
language plpgsql set search_path = public as $$
declare bad text;
begin
  if tg_op = 'DELETE' then
    if old.is_system then raise exception 'ROLE_SYSTEM' using errcode = 'P0001'; end if;
    if exists (select 1 from profiles where old.code = any(roles)) then raise exception 'ROLE_IN_USE' using errcode = 'P0001'; end if;
    return old;
  end if;
  if tg_op = 'UPDATE' and new.code <> old.code then
    raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Không đổi được mã vai trò';
  end if;
  if new.code = 'admin' then new.permissions := '{}'; end if;
  select x into bad from unnest(new.permissions) x where x not in (select code from app_permissions) limit 1;
  if bad is not null then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Quyền không tồn tại: ' || bad; end if;
  new.permissions := array(select distinct x from unnest(new.permissions) x order by 1);
  if tg_op = 'INSERT' then new.is_system := false; else new.is_system := old.is_system; end if;
  new.updated_at := now();
  return new;
end $$;
drop trigger if exists app_roles_guard on public.app_roles;
create trigger app_roles_guard before insert or update or delete on public.app_roles
  for each row execute function public.app_roles_guard();

-- ---------- hàm kiểm tra quyền ----------
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select 'admin' = any(roles) from profiles where id = auth.uid() and is_active), false)
$$;

create or replace function public.has_perm(p text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from profiles pr
    where pr.id = auth.uid() and pr.is_active
      and ('admin' = any(pr.roles)
           or exists (select 1 from app_roles r where r.code = any(pr.roles) and p = any(r.permissions))))
$$;

-- danh sách quyền của người đang đăng nhập (giao diện dùng để ẩn/hiện menu, nút)
create or replace function public.my_permissions() returns text[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(a.code order by a.sort_order), '{}') from app_permissions a where has_perm(a.code)
$$;

-- giữ tên cũ cho các policy/hàm đang dùng: vai trò cũ quy về quyền tương ứng
create or replace function public.has_role(r text) returns boolean
language sql stable security definer set search_path = public as $$
  select case r
    when 'admin' then is_admin()
    when 'requester' then has_perm('requests.write')
    when 'approver' then has_perm('requests.approve')
    when 'viewer' then exists (select 1 from profiles where id = auth.uid() and is_active)
    else is_admin() or exists (select 1 from profiles where id = auth.uid() and is_active and r = any(roles))
  end
$$;

create or replace function public.auth_sees_all() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select u.sees_all_companies from profiles p join units u on u.id = p.unit_id
                   where p.id = auth.uid() and p.is_active), false)
      or has_perm('scope.all_companies')
$$;

-- quyền ghi chứng từ của công ty c cho tính năng f ('requests' | 'po' | 'gate')
create or replace function public.can_write_company(c uuid, f text) returns boolean
language sql stable security definer set search_path = public as $$
  select has_perm(f || '.write') and (c = auth_company() or has_perm('scope.all_companies'))
$$;
create or replace function public.can_write_company(c uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.can_write_company(c, 'requests')
$$;

-- Các hàm của Đơn đặt hàng / Giấy vào cổng / Quy trình duyệt: đổi kiểm tra quyền sang quyền riêng của tính năng,
-- giữ nguyên phần thân hàm đang chạy trên CSDL (chạy lại không đổi gì thêm).
do $$
declare f record; def text; feat text;
begin
  for f in select p.oid, p.proname from pg_proc p
           where p.pronamespace = 'public'::regnamespace
             and p.proname in ('save_purchase_order', 'receive_purchase_order', 'cancel_purchase_order', 'delete_purchase_order',
                               'reopen_purchase_order', 'save_po_print_info',
                               'save_gate_pass', 'submit_gate_pass', 'record_gate_pass_result', 'cancel_gate_pass', 'delete_gate_pass',
                               'save_workflow')
  loop
    def := pg_get_functiondef(f.oid);
    feat := case when f.proname like '%purchase_order%' or f.proname like '%po_%' then 'po' else 'gate' end;
    def := regexp_replace(def, 'can_write_company\(([^(),]+)\)', 'can_write_company(\1, ''' || feat || ''')', 'g');
    def := replace(def, 'has_role(''admin'')', 'has_perm(''admin.workflows'')');
    execute def;
  end loop;
end $$;

-- ---------- policy theo quyền ----------
do $$
declare t text;
begin
  foreach t in array array['companies', 'units', 'work_items'] loop
    execute format('drop policy if exists %I on public.%I', t || '_admin', t);
    execute format('create policy %I on public.%I for all to authenticated using (public.has_perm(''admin.catalog'')) with check (public.has_perm(''admin.catalog''))', t || '_admin', t);
  end loop;
  foreach t in array array['materials', 'suppliers', 'supplier_materials'] loop
    execute format('drop policy if exists %I on public.%I', t || '_admin', t);
    execute format('create policy %I on public.%I for all to authenticated using (public.has_perm(''materials.write'')) with check (public.has_perm(''materials.write''))', t || '_admin', t);
  end loop;
end $$;

drop policy if exists wf_admin_update on public.approval_workflows;
create policy wf_admin_update on public.approval_workflows for update to authenticated
  using (public.has_perm('admin.workflows')) with check (public.has_perm('admin.workflows'));
drop policy if exists deleg_admin on public.step_delegations;
create policy deleg_admin on public.step_delegations for all to authenticated
  using (public.has_perm('admin.workflows')) with check (public.has_perm('admin.workflows'));

alter table public.app_permissions enable row level security;
alter table public.app_roles enable row level security;
drop policy if exists app_permissions_read on public.app_permissions;
create policy app_permissions_read on public.app_permissions for select to authenticated using (true);
drop policy if exists app_roles_read on public.app_roles;
create policy app_roles_read on public.app_roles for select to authenticated using (true);
drop policy if exists app_roles_write on public.app_roles;
create policy app_roles_write on public.app_roles for all to authenticated
  using (public.has_perm('admin.roles')) with check (public.has_perm('admin.roles'));

-- ---------- người dùng ----------
-- vai trò của người dùng phải là vai trò đã định nghĩa (thay cho ràng buộc 4 vai trò cố định)
alter table public.profiles drop constraint if exists profiles_roles_check;

create or replace function public.profiles_roles_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare bad text;
begin
  new.roles := array(select distinct x from unnest(coalesce(new.roles, '{}')) x order by 1);
  if cardinality(new.roles) = 0 then new.roles := '{viewer}'; end if;
  select x into bad from unnest(new.roles) x where x not in (select code from app_roles) limit 1;
  if bad is not null then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Vai trò không tồn tại: ' || bad; end if;
  -- chỉ Quản trị mới gán/bỏ vai trò Quản trị hoặc sửa tài khoản Quản trị (khi có người đăng nhập)
  if auth.uid() is not null and not is_admin() then
    if 'admin' = any(new.roles) or (tg_op = 'UPDATE' and 'admin' = any(old.roles)) then
      raise exception 'NOT_ALLOWED' using errcode = '42501', detail = 'Chỉ quản trị mới sửa được tài khoản quản trị';
    end if;
  end if;
  return new;
end $$;
drop trigger if exists profiles_roles_guard on public.profiles;
create trigger profiles_roles_guard before insert or update of roles on public.profiles
  for each row execute function public.profiles_roles_guard();

drop policy if exists profiles_admin on public.profiles;
create policy profiles_admin on public.profiles for all to authenticated
  using (public.has_perm('admin.users')) with check (public.has_perm('admin.users'));

drop function if exists public.admin_list_users();
create function public.admin_list_users()
returns table (id uuid, email text, full_name text, "position" text, unit_id uuid, roles text[], is_active boolean,
               last_sign_in_at timestamptz, created_at timestamptz)
language plpgsql stable security definer set search_path = public, auth as $$
begin
  if not has_perm('admin.users') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  return query
    select p.id, u.email::text, p.full_name, p.position, p.unit_id, p.roles, p.is_active, u.last_sign_in_at, p.created_at
    from profiles p join auth.users u on u.id = p.id
    order by p.is_active desc, p.full_name, u.email;
end $$;

create or replace function public.admin_create_user(p_email text, p_password text, p_full_name text, p_position text,
                                                    p_unit uuid, p_roles text[])
returns uuid language plpgsql security definer set search_path = public, auth, extensions as $$
declare uid uuid := gen_random_uuid(); e text := lower(trim(p_email));
begin
  if not has_perm('admin.users') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if e !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Email không hợp lệ'; end if;
  if length(coalesce(p_password, '')) < 8 then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Mật khẩu cần ít nhất 8 ký tự'; end if;
  if exists (select 1 from auth.users where lower(email) = e) then raise exception 'DUPLICATE_EMAIL' using errcode = 'P0001'; end if;
  if 'admin' = any(coalesce(p_roles, '{}')) and not is_admin() then
    raise exception 'NOT_ALLOWED' using errcode = '42501', detail = 'Chỉ quản trị mới gán được vai trò Quản trị';
  end if;

  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, email_change, email_change_token_new, recovery_token)
  values ('00000000-0000-0000-0000-000000000000', uid, 'authenticated', 'authenticated', e, crypt(p_password, gen_salt('bf')), now(),
          '{"provider":"email","providers":["email"]}', jsonb_build_object('full_name', p_full_name), now(), now(), '', '', '', '');
  insert into auth.identities (provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
  values (uid::text, uid, jsonb_build_object('sub', uid::text, 'email', e, 'email_verified', true), 'email', now(), now(), now());

  -- trigger on_auth_user_created đã tạo profile; ghi đơn vị, chức vụ, vai trò
  update profiles set full_name = coalesce(p_full_name, ''), position = coalesce(p_position, ''), unit_id = p_unit,
                      roles = coalesce(nullif(p_roles, '{}'), '{viewer}')
  where id = uid;
  return uid;
end $$;

-- sửa hồ sơ + khoá/mở khoá (khoá thì chặn đăng nhập luôn)
create or replace function public.admin_update_user(p_user uuid, p_full_name text, p_position text, p_unit uuid,
                                                    p_roles text[], p_active boolean)
returns void language plpgsql security definer set search_path = public, auth as $$
begin
  if not has_perm('admin.users') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  update profiles set full_name = coalesce(p_full_name, ''), position = coalesce(p_position, ''), unit_id = p_unit,
                      roles = coalesce(nullif(p_roles, '{}'), '{viewer}'), is_active = coalesce(p_active, true)
  where id = p_user;
  if not found then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Không tìm thấy người dùng'; end if;
  update auth.users set banned_until = case when coalesce(p_active, true) then null else now() + interval '100 years' end,
                        updated_at = now()
  where id = p_user;
end $$;

create or replace function public.admin_set_password(p_user uuid, p_password text) returns void
language plpgsql security definer set search_path = public, auth, extensions as $$
begin
  if not has_perm('admin.users') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if not is_admin() and exists (select 1 from profiles where id = p_user and 'admin' = any(roles)) then
    raise exception 'NOT_ALLOWED' using errcode = '42501', detail = 'Chỉ quản trị mới đổi được mật khẩu tài khoản quản trị';
  end if;
  if length(coalesce(p_password, '')) < 8 then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Mật khẩu cần ít nhất 8 ký tự'; end if;
  update auth.users set encrypted_password = crypt(p_password, gen_salt('bf')), updated_at = now() where id = p_user;
  if not found then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Không tìm thấy người dùng'; end if;
end $$;

-- người dùng đã khoá từ trước cũng bị chặn đăng nhập
update auth.users u set banned_until = now() + interval '100 years'
from public.profiles p where p.id = u.id and not p.is_active and u.banned_until is null;

revoke execute on function public.admin_list_users, public.admin_create_user, public.admin_set_password,
  public.admin_update_user from anon, public;
grant execute on function public.admin_list_users, public.admin_create_user, public.admin_set_password,
  public.admin_update_user, public.has_perm, public.is_admin, public.my_permissions to authenticated;

-- Kiểm tra: phải ra 4 vai trò mặc định và số người của từng vai trò
select r.code, r.name, cardinality(r.permissions) as so_quyen, (select count(*) from public.profiles p where r.code = any(p.roles)) as so_nguoi from public.app_roles r order by r.sort_order;

-- ===== supabase/deploy/update-13-quyen-noi-giao.sql =====
-- Cập nhật đợt 13 (2026-11-28): người có quyền Sửa danh mục chung được sửa người nhận hàng, địa điểm giao hàng. Chạy sau update-11 và update-12. Chạy lại nhiều lần vẫn an toàn.

-- Người nhận hàng, địa điểm giao hàng nằm trong trang Danh mục chung nên dùng quyền admin.catalog như các danh mục khác.
drop policy if exists delivery_options_admin on public.delivery_options;
create policy delivery_options_admin on public.delivery_options for all to authenticated
  using (public.has_perm('admin.catalog')) with check (public.has_perm('admin.catalog'));

-- ===== supabase/deploy/update-14-luy-ke-vat-tu.sql =====
-- Cập nhật đợt 14 (2026-11-28): lũy kế khối lượng vật tư đầu kỳ theo thầu phụ (đã báo nợ) làm căn cứ cột lũy kế trên phiếu đề nghị.
-- Chạy sau update-13. Chạy lại nhiều lần vẫn an toàn: mỗi lần nạp thay toàn bộ lũy kế của TV, VD, MT bằng dữ liệu trong file.

-- Lũy kế khối lượng vật tư đầu kỳ (đã báo nợ cho từng thầu phụ) làm căn cứ cột lũy kế trên phiếu đề nghị.
-- Lũy kế kỳ trước của một dòng = lũy kế đầu kỳ của công ty + các phiếu đã duyệt có ngày sau ngày chốt lũy kế.

-- tên bỏ dấu, chữ thường, gộp khoảng trắng (giống fold() trong src/lib/domain/material-match.ts)
create or replace function public.vn_fold(s text) returns text
language sql immutable parallel safe as $$
  select btrim(regexp_replace(regexp_replace(replace(lower(translate(normalize(coalesce(s, ''), NFC),
    'àáảãạăằắẳẵặâầấẩẫậèéẻẽẹêềếểễệìíỉĩịòóỏõọôồốổỗộơờớởỡợùúủũụưừứửữựỳýỷỹỵđÀÁẢÃẠĂẰẮẲẴẶÂẦẤẨẪẬÈÉẺẼẸÊỀẾỂỄỆÌÍỈĨỊÒÓỎÕỌÔỒỐỔỖỘƠỜỚỞỠỢÙÚỦŨỤƯỪỨỬỮỰỲÝỶỸỴĐ',
    'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyydaaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd')),
    '×', 'x'), '[^a-z0-9.,/x*%]+', ' ', 'g'), '\s+', ' ', 'g'))
$$;

-- tên bỏ phần chú thích trong ngoặc ở cuối: "Thép cây D10 CB500V (đơn giá theo kg)" → "thep cay d10 cb500v"
create or replace function public.vn_fold_base(s text) returns text
language sql immutable parallel safe as $$
  select public.vn_fold(regexp_replace(coalesce(s, ''), '\s*\([^()]*\)\s*$', ''))
$$;

create table if not exists public.material_baselines (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  supplier_code text not null default '',
  supplier_id uuid references public.suppliers(id) on delete set null,
  supplier_name text not null default '',
  material_id uuid references public.materials(id) on delete set null,
  name text not null,
  name_key text generated always as (public.vn_fold(name)) stored,
  unit text not null default '',
  qty numeric not null default 0,
  amount numeric,                         -- giá trị lũy kế trước thuế
  to_round int,                           -- đến đợt báo nợ
  as_of date,                             -- ngày cập nhật lũy kế: phiếu sau ngày này mới cộng thêm
  source text not null default '',
  imported_at timestamptz not null default now(),
  imported_by uuid references auth.users(id) default auth.uid()
);
create unique index if not exists material_baselines_uq on public.material_baselines (company_id, supplier_code, name_key);
create index if not exists material_baselines_material on public.material_baselines (company_id, material_id);
create index if not exists material_baselines_key on public.material_baselines (company_id, name_key);

alter table public.request_lines add column if not exists prev_qty numeric;

alter table public.material_baselines enable row level security;
drop policy if exists material_baselines_read on public.material_baselines;
create policy material_baselines_read on public.material_baselines for select to authenticated
  using (company_id = public.auth_company() or public.auth_sees_all() or public.has_perm('admin.catalog'));
-- ghi chỉ qua hàm import_material_baselines

-- Nạp lũy kế từ file JSON (định dạng luy_ke_khoi_luong_vat_tu_theo_thau_phu_import):
-- {xuat_ngay, nguon:{TV:..}, thau_phu:{TV:{vat_tu:[{ma_ncc, ten_ncc, ten_vat_tu, dvt, khoiluong_luy_ke,
--   gia_tri_luy_ke_truoc_thue, den_dot, ngay_cap_nhat:"dd/mm/yyyy"}]}}}
-- Mỗi công ty có trong file được thay toàn bộ lũy kế cũ. Không kiểm tra quyền: chỉ gọi từ SQL Editor hoặc hàm bọc bên dưới.
create or replace function public._load_material_baselines(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare k text; c uuid; n int := 0; matched int := 0; unknown text[] := '{}'; done text[] := '{}';
begin
  if p is null or jsonb_typeof(p->'thau_phu') <> 'object' then
    raise exception 'VALIDATION' using errcode = 'P0001', detail = 'File không đúng định dạng lũy kế (thiếu thau_phu)';
  end if;
  for k in select jsonb_object_keys(p->'thau_phu') loop
    select id into c from companies where code = k;
    if c is null then unknown := unknown || k; continue; end if;
    delete from material_baselines where company_id = c;
    insert into material_baselines (company_id, supplier_code, supplier_id, supplier_name, material_id, name, unit, qty, amount,
                                    to_round, as_of, source)
    select distinct on (x.ncc, vn_fold(x.ten)) c, x.ncc, s.id, x.ten_ncc, m.id, x.ten, x.dvt, x.qty, x.amount, x.dot, x.ngay,
           coalesce(p->'nguon'->>k, '') || case when p ? 'xuat_ngay' then ' (xuất ' || (p->>'xuat_ngay') || ')' else '' end
    from (
      select btrim(coalesce(v->>'ma_ncc', '')) ncc, btrim(coalesce(v->>'ten_ncc', '')) ten_ncc,
             btrim(regexp_replace(v->>'ten_vat_tu', '\s+', ' ', 'g')) ten, btrim(coalesce(v->>'dvt', '')) dvt,
             coalesce((v->>'khoiluong_luy_ke')::numeric, 0) qty, (v->>'gia_tri_luy_ke_truoc_thue')::numeric amount,
             (v->>'den_dot')::int dot,
             case when v->>'ngay_cap_nhat' ~ '^\d{1,2}/\d{1,2}/\d{4}$' then to_date(v->>'ngay_cap_nhat', 'DD/MM/YYYY')
                  when v->>'ngay_cap_nhat' ~ '^\d{4}-\d{2}-\d{2}' then (left(v->>'ngay_cap_nhat', 10))::date end ngay
      from jsonb_array_elements(coalesce(p->'thau_phu'->k->'vat_tu', '[]')) v
      where coalesce(btrim(v->>'ten_vat_tu'), '') <> ''
    ) x
    left join suppliers s on s.code = x.ncc
    -- tìm vật tư trong danh mục: ưu tiên vật tư của đúng NCC, tên đúng trước tên bỏ chú thích trong ngoặc
    left join lateral (
      select m.id from materials m
      where vn_fold(m.name) = vn_fold(x.ten) or vn_fold_base(m.name) = vn_fold_base(x.ten)
         or exists (select 1 from unnest(m.aliases) a where vn_fold(a) = vn_fold(x.ten) or vn_fold_base(a) = vn_fold_base(x.ten))
      order by (s.id is not null and exists (select 1 from supplier_materials sm where sm.material_id = m.id and sm.supplier_id = s.id)) desc,
               (vn_fold(m.name) = vn_fold(x.ten) or exists (select 1 from unnest(m.aliases) a where vn_fold(a) = vn_fold(x.ten))) desc,
               m.name
      limit 1
    ) m on true
    order by x.ncc, vn_fold(x.ten), x.ngay desc nulls last, x.dot desc nulls last
    on conflict (company_id, supplier_code, name_key) do update
      set qty = excluded.qty, amount = excluded.amount, to_round = excluded.to_round, as_of = excluded.as_of;
    done := done || k;
  end loop;
  select count(*), count(material_id) into n, matched from material_baselines b join companies co on co.id = b.company_id
  where co.code = any(done);
  return jsonb_build_object('companies', to_jsonb(done), 'rows', n, 'matched', matched, 'unknown_companies', to_jsonb(unknown));
end $$;

create or replace function public.import_material_baselines(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not has_perm('admin.catalog') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  return _load_material_baselines(p);
end $$;

-- Lũy kế kỳ trước của từng dòng phiếu (không kiểm tra quyền; dùng trong submit_request và hàm bọc request_cumulative)
-- prev_qty: theo ĐVT của dòng; phiếu thép: prev_pcs (cây), prev_kg (kg), quy đổi qua chiều dài cây × đơn trọng.
create or replace function public._request_cumulative(p_request uuid)
returns table (line_id uuid, prev_qty numeric, prev_pcs numeric, prev_kg numeric, base_qty numeric, base_as_of date)
language sql stable security definer set search_path = public as $$
  with r as (select * from requests where id = p_request),
  l as (
    select l.id, l.material_id, l.bar_length_m * l.unit_weight kpb,
           vn_fold(l.name) k1, vn_fold(coalesce(m.name, l.name)) k2, vn_fold_base(l.name) k3
    from request_lines l left join materials m on m.id = l.material_id
    where l.request_id = p_request
  ),
  b as (
    select l.id, max(b.as_of) as_of, sum(b.qty) qty,
           sum(case vn_fold(b.unit) when 'kg' then b.qty when 'tan' then b.qty * 1000 when 'cay' then b.qty * l.kpb end) kg,
           sum(case vn_fold(b.unit) when 'cay' then b.qty when 'kg' then b.qty / nullif(l.kpb, 0)
                                    when 'tan' then b.qty * 1000 / nullif(l.kpb, 0) end) pcs
    from l join r on true
    join material_baselines b on b.company_id = r.company_id
    left join materials bm on bm.id = b.material_id
    where ((l.material_id is not null and b.material_id = l.material_id) or b.name_key in (l.k1, l.k2)
           or vn_fold(bm.name) in (l.k1, l.k2) or vn_fold_base(b.name) = l.k3)
    group by l.id
  ),
  o as (
    select l.id, sum(coalesce(o.qty_approved, o.qty_requested)) qty, sum(coalesce(o.kg_approved, o.kg_requested)) kg
    from l join r on true left join b on b.id = l.id
    join request_lines o on o.request_id <> r.id
      and ((l.material_id is not null and o.material_id = l.material_id) or vn_fold(o.name) in (l.k1, l.k2))
    join requests orq on orq.id = o.request_id
    where orq.company_id = r.company_id and orq.form_type = r.form_type
      and orq.status in ('approved', 'ordered', 'delivered') and orq.request_date <= r.request_date
      -- đã có lũy kế đầu kỳ: chỉ cộng phiếu sau ngày chốt, trên mọi gói thầu (lũy kế tính cho cả công ty);
      -- chưa có: như trước, phiếu thép tính theo cùng gói thầu
      and (case when b.id is not null then b.as_of is null or orq.request_date > b.as_of
                else r.form_type <> 'steel' or orq.work_item_id is not distinct from r.work_item_id end)
    group by l.id
  )
  select l.id,
         coalesce(b.qty, 0) + coalesce(o.qty, 0),
         round(coalesce(b.pcs, 0)) + coalesce(o.qty, 0),
         round(coalesce(b.kg, 0)) + coalesce(o.kg, 0),
         b.qty, b.as_of
  from l left join b on b.id = l.id left join o on o.id = l.id
$$;

-- dùng cho phiếu nháp (chưa chụp lũy kế): người xem được phiếu mới xem được
create or replace function public.request_cumulative(p_request uuid)
returns table (line_id uuid, prev_qty numeric, prev_pcs numeric, prev_kg numeric, base_qty numeric, base_as_of date)
language sql stable security definer set search_path = public as $$
  select c.* from public._request_cumulative(p_request) c
  where exists (select 1 from requests r where r.id = p_request and can_view_request(r))
$$;

revoke execute on function public._load_material_baselines(jsonb), public._request_cumulative(uuid) from public, anon, authenticated;
grant execute on function public.import_material_baselines(jsonb), public.request_cumulative(uuid) to authenticated;

-- submit_request: chụp lũy kế kỳ trước cho mọi loại phiếu (trước đây chỉ phiếu thép)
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

  update request_lines l set prev_qty = c.prev_qty,
    prev_pcs = case when r.form_type = 'steel' then c.prev_pcs end,
    prev_kg = case when r.form_type = 'steel' then c.prev_kg end
  from _request_cumulative(p_request) c where c.line_id = l.id;

  update requests set status = 'in_review', workflow_id = wf, current_step_order = first_step, return_reason = null
  where id = p_request returning * into r;
  insert into approval_actions (request_id, step_order, step_name, action) values (p_request, null, null, 'submit');
  perform notify_step(p_request);
  return r;
end $$;

-- ---------- dữ liệu lũy kế xuất ngày 2026-11-28 (TV, VD, MT) ----------
select public._load_material_baselines($luyke${"xuat_ngay":"2026-11-28","du_an":"Nhà máy Nhiệt điện Long Phú 1","ghi_chu":"Lũy kế khối lượng đã báo nợ cho từng thầu phụ, theo cặp (ma_ncc, ten_vat_tu), lấy dòng đợt cao nhất trong tracking_bao_no_<TV|VD|MT> mới nhất. Dùng tên vật tư theo từng NCC, không gộp giữa các NCC.","nguon":{"TV":"tracking_bao_no_TV_v72.csv","VD":"tracking_bao_no_VD_v74.csv","MT":"tracking_bao_no_MT_v25.csv"},"thau_phu":{"TV":{"ten":"Công ty CP Tư vấn thiết kế Tư vấn giám sát và Xây dựng Bạch Đằng","so_dong":162,"vat_tu":[{"thau_phu":"TV","ma_ncc":"AnNam","ten_ncc":"Công ty TNHH Đầu tư Thương mại Dịch vụ An Nam","ten_vat_tu":"Gach be tong vien 80x55x35mm ( Con ke be tong NLSG 75W)","dvt":"Viên","khoiluong_luy_ke":512.0,"gia_tri_luy_ke_truoc_thue":1536000.0,"den_dot":4,"ngay_cap_nhat":"28/10/2026","dvt_nguon":"hstt"},{"thau_phu":"TV","ma_ncc":"AnNam","ten_ncc":"Công ty TNHH Đầu tư Thương mại Dịch vụ An Nam","ten_vat_tu":"Mang cuon nilon PE","dvt":"Kg","khoiluong_luy_ke":160.0,"gia_tri_luy_ke_truoc_thue":15200000.0,"den_dot":2,"ngay_cap_nhat":"08/08/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"AnThinh","ten_ncc":"Công ty TNHH Vật liệu Xây dựng và Xây dựng An Thịnh","ten_vat_tu":"Cát vàng","dvt":"m3","khoiluong_luy_ke":351.0,"gia_tri_luy_ke_truoc_thue":153163700.0,"den_dot":10,"ngay_cap_nhat":"20/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"AnThinh","ten_ncc":"Công ty TNHH Vật liệu Xây dựng và Xây dựng An Thịnh","ten_vat_tu":"Kẽm buộc","dvt":"kg","khoiluong_luy_ke":400.0,"gia_tri_luy_ke_truoc_thue":8000000.0,"den_dot":8,"ngay_cap_nhat":"02/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"AnThinh","ten_ncc":"Công ty TNHH Vật liệu Xây dựng và Xây dựng An Thịnh","ten_vat_tu":"Thép mạ nhôm kẽm","dvt":"kg","khoiluong_luy_ke":25.0,"gia_tri_luy_ke_truoc_thue":604550.0,"den_dot":5,"ngay_cap_nhat":"13/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"AnThinh","ten_ncc":"Công ty TNHH Vật liệu Xây dựng và Xây dựng An Thịnh","ten_vat_tu":"Thép phi 10","dvt":"cây","khoiluong_luy_ke":43.9727,"gia_tri_luy_ke_truoc_thue":4785712.0,"den_dot":9,"ngay_cap_nhat":"10/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"AnThinh","ten_ncc":"Công ty TNHH Vật liệu Xây dựng và Xây dựng An Thịnh","ten_vat_tu":"Thép phi 6","dvt":"kg","khoiluong_luy_ke":1057.836,"gia_tri_luy_ke_truoc_thue":17066216.0,"den_dot":8,"ngay_cap_nhat":"02/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"AnThinh","ten_ncc":"Công ty TNHH Vật liệu Xây dựng và Xây dựng An Thịnh","ten_vat_tu":"Thép phi 8","dvt":"kg","khoiluong_luy_ke":30.106,"gia_tri_luy_ke_truoc_thue":484929.0,"den_dot":10,"ngay_cap_nhat":"20/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"AnThinh","ten_ncc":"Công ty TNHH Vật liệu Xây dựng và Xây dựng An Thịnh","ten_vat_tu":"Xi măng","dvt":"bao","khoiluong_luy_ke":2415.0,"gia_tri_luy_ke_truoc_thue":192789739.0,"den_dot":10,"ngay_cap_nhat":"20/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"CongHieu","ten_ncc":"Công ty TNHH Thương mại và Sản xuất Cơ khí Công Hiếu","ten_vat_tu":"Bit song dau duong","dvt":"Cái","khoiluong_luy_ke":1450.0,"gia_tri_luy_ke_truoc_thue":8324073.0,"den_dot":1,"ngay_cap_nhat":"15/07/2026","dvt_nguon":"hstt"},{"thau_phu":"TV","ma_ncc":"DangLe","ten_ncc":"Công ty TNHH Xây dựng Đăng Lê","ten_vat_tu":"Gạch block 10 - KT: 19 x 10 x 39cm","dvt":"Viên","khoiluong_luy_ke":1050.0,"gia_tri_luy_ke_truoc_thue":11180556.0,"den_dot":8,"ngay_cap_nhat":"22/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"DangLe","ten_ncc":"Công ty TNHH Xây dựng Đăng Lê","ten_vat_tu":"Gạch block 20 - KT: 19 x 19 x 39cm","dvt":"Viên","khoiluong_luy_ke":34020.0,"gia_tri_luy_ke_truoc_thue":677250001.0,"den_dot":17,"ngay_cap_nhat":"31/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"DangLe","ten_ncc":"Công ty TNHH Xây dựng Đăng Lê","ten_vat_tu":"Gạch thẻ - KT: 4 x 8 x 18cm","dvt":"Viên","khoiluong_luy_ke":37500.0,"gia_tri_luy_ke_truoc_thue":61111111.0,"den_dot":11,"ngay_cap_nhat":"13/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"DangLe","ten_ncc":"Công ty TNHH Xây dựng Đăng Lê","ten_vat_tu":"Gạch ống KT: 8 x 8 x 18cm","dvt":"Viên","khoiluong_luy_ke":27000.0,"gia_tri_luy_ke_truoc_thue":54500000.0,"den_dot":11,"ngay_cap_nhat":"13/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"DatViet","ten_ncc":"Công ty TNHH Đạt Việt Plywood","ten_vat_tu":"Van ep phu phim 1220 x 2440 x 12mm","dvt":"Tấm","khoiluong_luy_ke":300.0,"gia_tri_luy_ke_truoc_thue":103000000.0,"den_dot":2,"ngay_cap_nhat":"10/07/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"DatViet","ten_ncc":"Công ty TNHH Đạt Việt Plywood","ten_vat_tu":"Van ep phu phim 1220 x 2440 x 15mm","dvt":"Tấm","khoiluong_luy_ke":400.0,"gia_tri_luy_ke_truoc_thue":164800000.0,"den_dot":5,"ngay_cap_nhat":"29/09/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"Ecotherms","ten_ncc":"Công ty cổ phần Ecotherms","ten_vat_tu":"Tấm cách nhiệt ECO XPS Foam TT36Kg/m3 (600x1200x50)mm","dvt":"Tấm","khoiluong_luy_ke":3473.0,"gia_tri_luy_ke_truoc_thue":280062720.0,"den_dot":1,"ngay_cap_nhat":"12/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"GPSVN","ten_ncc":"Công ty TNHH GPS Việt Nam","ten_vat_tu":"Erostick 3mm cat (Mang chong tham kho nong)","dvt":"M2","khoiluong_luy_ke":650.0,"gia_tri_luy_ke_truoc_thue":77350000.0,"den_dot":1,"ngay_cap_nhat":"28/08/2026","dvt_nguon":"hstt"},{"thau_phu":"TV","ma_ncc":"GPSVN","ten_ncc":"Công ty TNHH GPS Việt Nam","ten_vat_tu":"GPS Membrane (Mang nhu tuong chong tham va dan hoi goc bitum)","dvt":"Kg","khoiluong_luy_ke":2000.0,"gia_tri_luy_ke_truoc_thue":84000000.0,"den_dot":7,"ngay_cap_nhat":"03/11/2026","dvt_nguon":"hstt"},{"thau_phu":"TV","ma_ncc":"GPSVN","ten_ncc":"Công ty TNHH GPS Việt Nam","ten_vat_tu":"GPS Waterstop V250 (Bang can nuoc PVC xu ly mach ngung be tong)","dvt":"M","khoiluong_luy_ke":600.0,"gia_tri_luy_ke_truoc_thue":84000000.0,"den_dot":3,"ngay_cap_nhat":"29/09/2026","dvt_nguon":"hstt"},{"thau_phu":"TV","ma_ncc":"GPSVN","ten_ncc":"Công ty TNHH GPS Việt Nam","ten_vat_tu":"Van chuyen","dvt":"Chuyến","khoiluong_luy_ke":4.0,"gia_tri_luy_ke_truoc_thue":15668800.0,"den_dot":7,"ngay_cap_nhat":"03/11/2026","dvt_nguon":"hstt"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bê tông C10R28 độ sụt 12±2","dvt":"m³","khoiluong_luy_ke":298.4,"gia_tri_luy_ke_truoc_thue":590832000.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bê tông C21R27 độ sụt 12±2","dvt":"m³","khoiluong_luy_ke":110.0,"gia_tri_luy_ke_truoc_thue":238700000.0,"den_dot":1,"ngay_cap_nhat":"30/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bê tông C21R28 độ sụt 12±2","dvt":"m³","khoiluong_luy_ke":737.5,"gia_tri_luy_ke_truoc_thue":1534000000.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bê tông C28R28 độ sụt 12±2","dvt":"m³","khoiluong_luy_ke":2466.5,"gia_tri_luy_ke_truoc_thue":5376969992.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bê tông C35R28 độ sụt 12±2","dvt":"m³","khoiluong_luy_ke":163.0,"gia_tri_luy_ke_truoc_thue":366750000.0,"den_dot":1,"ngay_cap_nhat":"30/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bê tông lạnh C35R28 độ sụt 12±2","dvt":"m³","khoiluong_luy_ke":350.5,"gia_tri_luy_ke_truoc_thue":802645000.0,"den_dot":1,"ngay_cap_nhat":"30/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bù vận chuyển","dvt":"chuyến","khoiluong_luy_ke":83.0,"gia_tri_luy_ke_truoc_thue":46111146.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm bê tông cần (cột, dầm)","dvt":"m³","khoiluong_luy_ke":276.0,"gia_tri_luy_ke_truoc_thue":39697500.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm bê tông cần (cột, dầm) (trên 42m) (tính theo ca)","dvt":"ca","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":10560000.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm bê tông cần (cột, dầm) (tính theo ca)","dvt":"ca","khoiluong_luy_ke":4.0,"gia_tri_luy_ke_truoc_thue":16280000.0,"den_dot":3,"ngay_cap_nhat":"31/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm bê tông cần (sàn, móng)","dvt":"m³","khoiluong_luy_ke":1803.5,"gia_tri_luy_ke_truoc_thue":243683000.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm bê tông cần (sàn, móng) (trên 42m) (tính theo ca)","dvt":"ca","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":4730000.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm bê tông cần (sàn, móng) (tính theo ca)","dvt":"ca","khoiluong_luy_ke":6.0,"gia_tri_luy_ke_truoc_thue":23100000.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (cột, đường ống 100m)","dvt":"ca","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":6600000.0,"den_dot":1,"ngay_cap_nhat":"30/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (cột, đường ống 55m)","dvt":"m³","khoiluong_luy_ke":50.5,"gia_tri_luy_ke_truoc_thue":9191000.0,"den_dot":1,"ngay_cap_nhat":"30/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (cột, đường ống 80m)","dvt":"ca","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":6160000.0,"den_dot":1,"ngay_cap_nhat":"30/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (cột, đường ống 85m)","dvt":"m³","khoiluong_luy_ke":50.5,"gia_tri_luy_ke_truoc_thue":11009000.0,"den_dot":1,"ngay_cap_nhat":"30/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (nền, đường ống 75m)","dvt":"m³","khoiluong_luy_ke":132.0,"gia_tri_luy_ke_truoc_thue":25608000.0,"den_dot":1,"ngay_cap_nhat":"30/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (nền, đường ống 85m)","dvt":"m³","khoiluong_luy_ke":390.0,"gia_tri_luy_ke_truoc_thue":80340000.0,"den_dot":1,"ngay_cap_nhat":"30/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (nền, đường ống 91m)","dvt":"m³","khoiluong_luy_ke":93.5,"gia_tri_luy_ke_truoc_thue":20383000.0,"den_dot":2,"ngay_cap_nhat":"31/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (sàn cao 19.5m, đường ống 70m)","dvt":"m³","khoiluong_luy_ke":27.5,"gia_tri_luy_ke_truoc_thue":5335000.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (sàn, đường ống 85m)","dvt":"m³","khoiluong_luy_ke":170.0,"gia_tri_luy_ke_truoc_thue":35020000.0,"den_dot":3,"ngay_cap_nhat":"31/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Chuyển chân bơm","dvt":"lần","khoiluong_luy_ke":9.0,"gia_tri_luy_ke_truoc_thue":8035000.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Phụ thu ca bơm chờ","dvt":"ca","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2484000.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Vữa M75","dvt":"m³","khoiluong_luy_ke":45.0,"gia_tri_luy_ke_truoc_thue":75375000.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Xe bồn chở nước","dvt":"chuyến","khoiluong_luy_ke":3.0,"gia_tri_luy_ke_truoc_thue":1388889.0,"den_dot":1,"ngay_cap_nhat":"30/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HoaiThanh","ten_ncc":"Công ty TNHH MTV Vật liệu Xây dựng và Xây dựng Hoài Thanh","ten_vat_tu":"Cát Vàng","dvt":"m3","khoiluong_luy_ke":269.0,"gia_tri_luy_ke_truoc_thue":117608295.0,"den_dot":10,"ngay_cap_nhat":"11/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HoaiThanh","ten_ncc":"Công ty TNHH MTV Vật liệu Xây dựng và Xây dựng Hoài Thanh","ten_vat_tu":"Kẽm buộc","dvt":"kg","khoiluong_luy_ke":5000.0,"gia_tri_luy_ke_truoc_thue":97727273.0,"den_dot":1,"ngay_cap_nhat":"21/04/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HoaiThanh","ten_ncc":"Công ty TNHH MTV Vật liệu Xây dựng và Xây dựng Hoài Thanh","ten_vat_tu":"Thép D12","dvt":"cây","khoiluong_luy_ke":200.0,"gia_tri_luy_ke_truoc_thue":32727273.0,"den_dot":1,"ngay_cap_nhat":"21/04/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HoaiThanh","ten_ncc":"Công ty TNHH MTV Vật liệu Xây dựng và Xây dựng Hoài Thanh","ten_vat_tu":"Thép D6","dvt":"kg","khoiluong_luy_ke":82.462,"gia_tri_luy_ke_truoc_thue":1474887.0,"den_dot":10,"ngay_cap_nhat":"11/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HoaiThanh","ten_ncc":"Công ty TNHH MTV Vật liệu Xây dựng và Xây dựng Hoài Thanh","ten_vat_tu":"Xi măng","dvt":"bao","khoiluong_luy_ke":1418.0,"gia_tri_luy_ke_truoc_thue":112079364.0,"den_dot":10,"ngay_cap_nhat":"11/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Dau bit phun PVC-U ISO DN 110 PN6","dvt":"Cái","khoiluong_luy_ke":90.0,"gia_tri_luy_ke_truoc_thue":2120400.0,"den_dot":8,"ngay_cap_nhat":"05/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Dau bit phun PVC-U ISO DN 160 PN6","dvt":"Cái","khoiluong_luy_ke":40.0,"gia_tri_luy_ke_truoc_thue":2356000.0,"den_dot":8,"ngay_cap_nhat":"05/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Dau bit phun PVC-U ISO DN 200 PN6","dvt":"Cái","khoiluong_luy_ke":290.0,"gia_tri_luy_ke_truoc_thue":39313850.0,"den_dot":11,"ngay_cap_nhat":"29/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Keo dan PVC-U 1000gr(co choi)","dvt":"Hộp","khoiluong_luy_ke":90.0,"gia_tri_luy_ke_truoc_thue":14013000.0,"den_dot":8,"ngay_cap_nhat":"05/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Noi goc 45do phun PVC-U ISO DN 110 PN10","dvt":"Cái","khoiluong_luy_ke":20.0,"gia_tri_luy_ke_truoc_thue":1278700.0,"den_dot":4,"ngay_cap_nhat":"07/08/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Noi goc 45do phun PVC-U ISO DN 110 PN6","dvt":"Cái","khoiluong_luy_ke":70.0,"gia_tri_luy_ke_truoc_thue":2620100.0,"den_dot":8,"ngay_cap_nhat":"05/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Noi goc 45do phun PVC-U ISO DN 160 PN6","dvt":"Cái","khoiluong_luy_ke":70.0,"gia_tri_luy_ke_truoc_thue":7634200.0,"den_dot":8,"ngay_cap_nhat":"05/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Noi goc 45do phun PVC-U ISO DN 160 PN8","dvt":"Cái","khoiluong_luy_ke":112.0,"gia_tri_luy_ke_truoc_thue":14034160.0,"den_dot":4,"ngay_cap_nhat":"07/08/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Noi goc 45do phun PVC-U ISO DN 200 PN6","dvt":"Cái","khoiluong_luy_ke":120.0,"gia_tri_luy_ke_truoc_thue":25080000.0,"den_dot":8,"ngay_cap_nhat":"05/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Noi goc 90do phun PVC-U ISO DN 110 PN10","dvt":"Cái","khoiluong_luy_ke":6.0,"gia_tri_luy_ke_truoc_thue":444030.0,"den_dot":6,"ngay_cap_nhat":"11/09/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Noi goc 90do phun PVC-U ISO DN 160 PN10","dvt":"Cái","khoiluong_luy_ke":26.0,"gia_tri_luy_ke_truoc_thue":7615010.0,"den_dot":5,"ngay_cap_nhat":"21/08/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Noi thang phun PVC-U DN 200 PN10","dvt":"Cái","khoiluong_luy_ke":50.0,"gia_tri_luy_ke_truoc_thue":8896000.0,"den_dot":2,"ngay_cap_nhat":"10/07/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Noi thang phun PVC-U ISO DN 160 PN6","dvt":"Cái","khoiluong_luy_ke":40.0,"gia_tri_luy_ke_truoc_thue":3184400.0,"den_dot":12,"ngay_cap_nhat":"12/11/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Noi thang phun PVC-U ISO DN 200 PN6","dvt":"Cái","khoiluong_luy_ke":150.0,"gia_tri_luy_ke_truoc_thue":26405250.0,"den_dot":10,"ngay_cap_nhat":"27/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Ong PVC-U he met(ISO) DN 110 x 2.7mm PN5 - 4m","dvt":"Mét","khoiluong_luy_ke":280.0,"gia_tri_luy_ke_truoc_thue":23434600.0,"den_dot":8,"ngay_cap_nhat":"05/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Ong PVC-U he met(ISO) DN 110 x 4.2mm PN8 - 4m","dvt":"Mét","khoiluong_luy_ke":88.0,"gia_tri_luy_ke_truoc_thue":11737440.0,"den_dot":4,"ngay_cap_nhat":"07/08/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Ong PVC-U he met(ISO) DN 160 x 3.2mm PN4 - 4m","dvt":"Mét","khoiluong_luy_ke":400.0,"gia_tri_luy_ke_truoc_thue":58672000.0,"den_dot":12,"ngay_cap_nhat":"12/11/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Ong PVC-U he met(ISO) DN 160 x 6.2mm PN8 - 4m","dvt":"Mét","khoiluong_luy_ke":688.0,"gia_tri_luy_ke_truoc_thue":175622320.0,"den_dot":4,"ngay_cap_nhat":"07/08/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Ong PVC-U he met(ISO) DN 200 x 3.9mm PN4 - 4m","dvt":"Mét","khoiluong_luy_ke":10720.0,"gia_tri_luy_ke_truoc_thue":2362688000.0,"den_dot":14,"ngay_cap_nhat":"25/11/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Ong PVC-U he met(ISO) DN 200 x 4.9mm PN5 - 4m","dvt":"Mét","khoiluong_luy_ke":960.0,"gia_tri_luy_ke_truoc_thue":255724800.0,"den_dot":5,"ngay_cap_nhat":"21/08/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Ong PVC-U he met(ISO) DN 200 x 7.7mm PN8 - 4m","dvt":"Mét","khoiluong_luy_ke":1056.0,"gia_tri_luy_ke_truoc_thue":351521280.0,"den_dot":2,"ngay_cap_nhat":"10/07/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Ong PVC-U he met(ISO) DN 27 x 1.6mm PN12.5 - 4m","dvt":"Mét","khoiluong_luy_ke":3600.0,"gia_tri_luy_ke_truoc_thue":44460000.0,"den_dot":11,"ngay_cap_nhat":"29/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Ong PVC-U he met(ISO) DN 75 x 1.9mm PN5 - 4m","dvt":"Mét","khoiluong_luy_ke":36.0,"gia_tri_luy_ke_truoc_thue":1446660.0,"den_dot":5,"ngay_cap_nhat":"21/08/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"TV","ma_ncc":"LinhPhuong","ten_ncc":"Công ty TNHH MTV TM DV Linh Phượng","ten_vat_tu":"Gạch block - KT: 10 x 19 x 39cm","dvt":"Viên","khoiluong_luy_ke":2400.0,"gia_tri_luy_ke_truoc_thue":33000000.0,"den_dot":8,"ngay_cap_nhat":"19/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"LinhPhuong","ten_ncc":"Công ty TNHH MTV TM DV Linh Phượng","ten_vat_tu":"Gạch block - KT: 19 x 19 x 39cm","dvt":"Viên","khoiluong_luy_ke":26250.0,"gia_tri_luy_ke_truoc_thue":486354167.0,"den_dot":8,"ngay_cap_nhat":"19/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"LinhPhuong","ten_ncc":"Công ty TNHH MTV TM DV Linh Phượng","ten_vat_tu":"Gạch thẻ - KT: 4 x 8 x 18cm","dvt":"Viên","khoiluong_luy_ke":25344.0,"gia_tri_luy_ke_truoc_thue":44806664.0,"den_dot":7,"ngay_cap_nhat":"07/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"LinhPhuong","ten_ncc":"Công ty TNHH MTV TM DV Linh Phượng","ten_vat_tu":"Gạch ống KT: 8 x 8 x 18cm","dvt":"Viên","khoiluong_luy_ke":44064.0,"gia_tri_luy_ke_truoc_thue":96480001.0,"den_dot":8,"ngay_cap_nhat":"19/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"NgocThanhNam","ten_ncc":"Công ty TNHH SX TM DV Ngọc Thành Nam","ten_vat_tu":"Thép cây D10 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":19534.0,"gia_tri_luy_ke_truoc_thue":312423635.0,"den_dot":2,"ngay_cap_nhat":"20/04/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"NgocThanhNam","ten_ncc":"Công ty TNHH SX TM DV Ngọc Thành Nam","ten_vat_tu":"Thép cây D12 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":3325.0,"gia_tri_luy_ke_truoc_thue":54530000.0,"den_dot":2,"ngay_cap_nhat":"20/04/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"NgocThanhNam","ten_ncc":"Công ty TNHH SX TM DV Ngọc Thành Nam","ten_vat_tu":"Thép cây D16 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":40965.0,"gia_tri_luy_ke_truoc_thue":649146788.0,"den_dot":3,"ngay_cap_nhat":"11/05/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"NgocThanhNam","ten_ncc":"Công ty TNHH SX TM DV Ngọc Thành Nam","ten_vat_tu":"Thép cây D20 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":20460.0,"gia_tri_luy_ke_truoc_thue":328305596.0,"den_dot":3,"ngay_cap_nhat":"11/05/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"NgocThanhNam","ten_ncc":"Công ty TNHH SX TM DV Ngọc Thành Nam","ten_vat_tu":"Thép cây D25 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":28063.0,"gia_tri_luy_ke_truoc_thue":452812200.0,"den_dot":3,"ngay_cap_nhat":"11/05/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"NgocThanhNam","ten_ncc":"Công ty TNHH SX TM DV Ngọc Thành Nam","ten_vat_tu":"Thép cây D32 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":42819.0,"gia_tri_luy_ke_truoc_thue":675522820.0,"den_dot":3,"ngay_cap_nhat":"11/05/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"NhanLuat","ten_ncc":"Công ty cổ phần thép Nhân Luật Miền Nam","ten_vat_tu":"Thép cuộn D6 CB240T (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":2107.0,"gia_tri_luy_ke_truoc_thue":32637430.0,"den_dot":1,"ngay_cap_nhat":"11/05/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"NhanLuat","ten_ncc":"Công ty cổ phần thép Nhân Luật Miền Nam","ten_vat_tu":"Thép cây D10 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":6353.0,"gia_tri_luy_ke_truoc_thue":98407970.0,"den_dot":1,"ngay_cap_nhat":"11/05/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"NhanLuat","ten_ncc":"Công ty cổ phần thép Nhân Luật Miền Nam","ten_vat_tu":"Thép cây D16 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":19965.0,"gia_tri_luy_ke_truoc_thue":305464500.0,"den_dot":1,"ngay_cap_nhat":"11/05/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"NhanLuat","ten_ncc":"Công ty cổ phần thép Nhân Luật Miền Nam","ten_vat_tu":"Thép cây D20 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":16472.0,"gia_tri_luy_ke_truoc_thue":252021600.0,"den_dot":1,"ngay_cap_nhat":"11/05/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"NhanLuat","ten_ncc":"Công ty cổ phần thép Nhân Luật Miền Nam","ten_vat_tu":"Thép cây D25 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":16216.0,"gia_tri_luy_ke_truoc_thue":250537200.0,"den_dot":1,"ngay_cap_nhat":"11/05/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"NhanLuat","ten_ncc":"Công ty cổ phần thép Nhân Luật Miền Nam","ten_vat_tu":"Thép cây D28 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":3228.0,"gia_tri_luy_ke_truoc_thue":49872600.0,"den_dot":1,"ngay_cap_nhat":"11/05/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"NhanLuat","ten_ncc":"Công ty cổ phần thép Nhân Luật Miền Nam","ten_vat_tu":"Thép cây D32 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":3322.0,"gia_tri_luy_ke_truoc_thue":51324900.0,"den_dot":1,"ngay_cap_nhat":"11/05/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"NhatTien","ten_ncc":"Công ty cổ phần thép Nhật Tiến","ten_vat_tu":"Thép cuộn D6 CB240T (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":2327.0,"gia_tri_luy_ke_truoc_thue":35835800.0,"den_dot":5,"ngay_cap_nhat":"22/07/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"NhatTien","ten_ncc":"Công ty cổ phần thép Nhật Tiến","ten_vat_tu":"Thép cuộn D8 CB300V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":2110.0,"gia_tri_luy_ke_truoc_thue":32494000.0,"den_dot":2,"ngay_cap_nhat":"15/06/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"NhatTien","ten_ncc":"Công ty cổ phần thép Nhật Tiến","ten_vat_tu":"Thép cây D10 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":90670.0,"gia_tri_luy_ke_truoc_thue":1381233370.0,"den_dot":5,"ngay_cap_nhat":"22/07/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"NhatTien","ten_ncc":"Công ty cổ phần thép Nhật Tiến","ten_vat_tu":"Thép cây D12 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":15272.0,"gia_tri_luy_ke_truoc_thue":226143900.0,"den_dot":5,"ngay_cap_nhat":"22/07/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"NhatTien","ten_ncc":"Công ty cổ phần thép Nhật Tiến","ten_vat_tu":"Thép cây D16 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":66550.0,"gia_tri_luy_ke_truoc_thue":1018168690.0,"den_dot":2,"ngay_cap_nhat":"15/06/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"NhatTien","ten_ncc":"Công ty cổ phần thép Nhật Tiến","ten_vat_tu":"Thép cây D20 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":20808.0,"gia_tri_luy_ke_truoc_thue":311718290.0,"den_dot":5,"ngay_cap_nhat":"22/07/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"NhatTien","ten_ncc":"Công ty cổ phần thép Nhật Tiến","ten_vat_tu":"Thép cây D28 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":5550.0,"gia_tri_luy_ke_truoc_thue":86302500.0,"den_dot":1,"ngay_cap_nhat":"21/05/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Chất ngăn nước Sikaproof membrane","dvt":"Kg","khoiluong_luy_ke":200.0,"gia_tri_luy_ke_truoc_thue":13264000.0,"den_dot":1,"ngay_cap_nhat":"15/04/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Keo Hilti HIT-RE 500 V4","dvt":"Tuýp","khoiluong_luy_ke":5.0,"gia_tri_luy_ke_truoc_thue":5000000.0,"den_dot":4,"ngay_cap_nhat":"11/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Lớp phủ sàn Sikafloor Chapdur Grey 25kg","dvt":"Kg","khoiluong_luy_ke":12750.0,"gia_tri_luy_ke_truoc_thue":88890000.0,"den_dot":14,"ngay_cap_nhat":"29/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Phụ gia bê tông chống thấm Sika Latex 25L","dvt":"Lít","khoiluong_luy_ke":325.0,"gia_tri_luy_ke_truoc_thue":29076000.0,"den_dot":3,"ngay_cap_nhat":"19/05/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Sika Refit 2000","dvt":"Kg","khoiluong_luy_ke":200.0,"gia_tri_luy_ke_truoc_thue":5892000.0,"den_dot":5,"ngay_cap_nhat":"26/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Sikadur 31CF","dvt":"Kg","khoiluong_luy_ke":24.0,"gia_tri_luy_ke_truoc_thue":5588400.0,"den_dot":11,"ngay_cap_nhat":"05/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Sikafloor 2 Syntop 1 VN","dvt":"Kg","khoiluong_luy_ke":8000.0,"gia_tri_luy_ke_truoc_thue":122880000.0,"den_dot":4,"ngay_cap_nhat":"11/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Vữa rót Sikagrout 214-11","dvt":"Kg","khoiluong_luy_ke":700.0,"gia_tri_luy_ke_truoc_thue":10364000.0,"den_dot":11,"ngay_cap_nhat":"05/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"SieuViet","ten_ncc":"CÔNG TY TNHH MÁY XÂY DỰNG TỰ ĐỘNG SIÊU VIỆT","ten_vat_tu":"Dầu nhờn Castrol CRB TurboMax 20W50 CI4/209L","dvt":"Phuy","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":17500000.0,"den_dot":2,"ngay_cap_nhat":"02/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"SieuViet","ten_ncc":"CÔNG TY TNHH MÁY XÂY DỰNG TỰ ĐỘNG SIÊU VIỆT","ten_vat_tu":"Dầu nhờn Castrol Hyspin AWS68/209L","dvt":"Phuy","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":15500000.0,"den_dot":2,"ngay_cap_nhat":"02/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"SieuViet","ten_ncc":"CÔNG TY TNHH MÁY XÂY DỰNG TỰ ĐỘNG SIÊU VIỆT","ten_vat_tu":"Xe lu rung Mikasa MRH-601DS (đã qua sử dụng)","dvt":"Chiếc","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":85000000.0,"den_dot":2,"ngay_cap_nhat":"02/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"SonKhangNguyen","ten_ncc":"Công ty TNHH Đầu tư Xây dựng và Thương mại Khang Nguyễn","ten_vat_tu":"Bột bả nội thất cao cấp Jotun Putty Interior Premium 40Kg","dvt":"Bao","khoiluong_luy_ke":90.0,"gia_tri_luy_ke_truoc_thue":24840000.0,"den_dot":1,"ngay_cap_nhat":"24/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"SonKhangNguyen","ten_ncc":"Công ty TNHH Đầu tư Xây dựng và Thương mại Khang Nguyễn","ten_vat_tu":"Essence Sơn lót chống kiềm Easy Primer 18L","dvt":"Thùng","khoiluong_luy_ke":20.0,"gia_tri_luy_ke_truoc_thue":34920000.0,"den_dot":1,"ngay_cap_nhat":"24/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"SonKhangNguyen","ten_ncc":"Công ty TNHH Đầu tư Xây dựng và Thương mại Khang Nguyễn","ten_vat_tu":"Sơn Essence Dễ Lau Chùi Easy Clean 18L (RAL 9002)","dvt":"Thùng","khoiluong_luy_ke":40.0,"gia_tri_luy_ke_truoc_thue":69840000.0,"den_dot":1,"ngay_cap_nhat":"24/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"SonPhucChau","ten_ncc":"Công ty TNHH Thương mại và Xây lắp Phúc Châu","ten_vat_tu":"Bột bả ngoại thất Nippon Weatherbond Skimcoat 40Kg","dvt":"Bao","khoiluong_luy_ke":100.0,"gia_tri_luy_ke_truoc_thue":30000000.0,"den_dot":2,"ngay_cap_nhat":"31/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"SonPhucChau","ten_ncc":"Công ty TNHH Thương mại và Xây lắp Phúc Châu","ten_vat_tu":"Bột bả nội thất Nippon Interior Skimcoat 40Kg","dvt":"Bao","khoiluong_luy_ke":70.0,"gia_tri_luy_ke_truoc_thue":16100000.0,"den_dot":2,"ngay_cap_nhat":"31/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"SonPhucChau","ten_ncc":"Công ty TNHH Thương mại và Xây lắp Phúc Châu","ten_vat_tu":"Cước vận chuyển từ KCN Biên Hòa 2 đi Sóc Trăng (TP Cần Thơ)","dvt":"Chuyến","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":4826700.0,"den_dot":2,"ngay_cap_nhat":"31/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"SonPhucChau","ten_ncc":"Công ty TNHH Thương mại và Xây lắp Phúc Châu","ten_vat_tu":"Sơn lót ngoại thất Nippon Weatherbond Sealer 18L","dvt":"Thùng","khoiluong_luy_ke":20.0,"gia_tri_luy_ke_truoc_thue":27000000.0,"den_dot":2,"ngay_cap_nhat":"31/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"SonPhucChau","ten_ncc":"Công ty TNHH Thương mại và Xây lắp Phúc Châu","ten_vat_tu":"Sơn lót nội thất Nippon Interior Sealer 18L","dvt":"Thùng","khoiluong_luy_ke":20.0,"gia_tri_luy_ke_truoc_thue":20000000.0,"den_dot":2,"ngay_cap_nhat":"31/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"SonPhucChau","ten_ncc":"Công ty TNHH Thương mại và Xây lắp Phúc Châu","ten_vat_tu":"Sơn phủ ngoại thất Nippon Weatherbond 0597 JT 18L","dvt":"Thùng","khoiluong_luy_ke":7.0,"gia_tri_luy_ke_truoc_thue":16240000.0,"den_dot":2,"ngay_cap_nhat":"31/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"SonPhucChau","ten_ncc":"Công ty TNHH Thương mại và Xây lắp Phúc Châu","ten_vat_tu":"Sơn phủ ngoại thất Nippon Weatherbond T2994S 18L","dvt":"Thùng","khoiluong_luy_ke":30.0,"gia_tri_luy_ke_truoc_thue":69600000.0,"den_dot":2,"ngay_cap_nhat":"31/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"SonPhucChau","ten_ncc":"Công ty TNHH Thương mại và Xây lắp Phúc Châu","ten_vat_tu":"Sơn phủ nội thất Nippon Super Easy Wash RAL9002 17L","dvt":"Thùng","khoiluong_luy_ke":40.0,"gia_tri_luy_ke_truoc_thue":60000000.0,"den_dot":2,"ngay_cap_nhat":"31/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"SongThin","ten_ncc":"Công ty TNHH Thương mại Song Thìn","ten_vat_tu":"Thép cây D10 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":48799.0,"gia_tri_luy_ke_truoc_thue":746766150.0,"den_dot":14,"ngay_cap_nhat":"04/11/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"SongThin","ten_ncc":"Công ty TNHH Thương mại Song Thìn","ten_vat_tu":"Thép cây D12 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":66493.0,"gia_tri_luy_ke_truoc_thue":1004908730.0,"den_dot":17,"ngay_cap_nhat":"23/11/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"SongThin","ten_ncc":"Công ty TNHH Thương mại Song Thìn","ten_vat_tu":"Thép cây D16 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":53240.0,"gia_tri_luy_ke_truoc_thue":809913500.0,"den_dot":17,"ngay_cap_nhat":"23/11/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"SongThin","ten_ncc":"Công ty TNHH Thương mại Song Thìn","ten_vat_tu":"Thép cây D20 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":6589.0,"gia_tri_luy_ke_truoc_thue":98505550.0,"den_dot":4,"ngay_cap_nhat":"27/08/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"SongThin","ten_ncc":"Công ty TNHH Thương mại Song Thìn","ten_vat_tu":"Thép cây D25 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":22702.0,"gia_tri_luy_ke_truoc_thue":342313800.0,"den_dot":12,"ngay_cap_nhat":"09/10/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"SongThin","ten_ncc":"Công ty TNHH Thương mại Song Thìn","ten_vat_tu":"Thép cây D32 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":2584.0,"gia_tri_luy_ke_truoc_thue":38889200.0,"den_dot":2,"ngay_cap_nhat":"10/08/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"TV","ma_ncc":"TamHoaPhat","ten_ncc":"Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát","ten_vat_tu":"Khóa cùm tĩnh D49","dvt":"Cái","khoiluong_luy_ke":3200.0,"gia_tri_luy_ke_truoc_thue":64000000.0,"den_dot":23,"ngay_cap_nhat":"19/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TamHoaPhat","ten_ncc":"Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát","ten_vat_tu":"Thang giàn giáo mạ kẽm dùng cho giáo H 1,7m","dvt":"cái","khoiluong_luy_ke":280.0,"gia_tri_luy_ke_truoc_thue":122400000.0,"den_dot":30,"ngay_cap_nhat":"23/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TamHoaPhat","ten_ncc":"Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát","ten_vat_tu":"Ống tuýp kẽm D42 dày 1,8mm dài 6m","dvt":"cây","khoiluong_luy_ke":61.0,"gia_tri_luy_ke_truoc_thue":15555000.0,"den_dot":23,"ngay_cap_nhat":"19/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TamHoaThepGiaCong","ten_ncc":"Doanh nghiệp tư nhân Tám Hoa","ten_vat_tu":"Thép hình H125x125","dvt":"Kg","khoiluong_luy_ke":1568.43,"gia_tri_luy_ke_truoc_thue":28545454.0,"den_dot":7,"ngay_cap_nhat":"27/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TamHoaThepGiaCong","ten_ncc":"Doanh nghiệp tư nhân Tám Hoa","ten_vat_tu":"Thép hình I150x75","dvt":"Kg","khoiluong_luy_ke":3033.76,"gia_tri_luy_ke_truoc_thue":56109091.0,"den_dot":6,"ngay_cap_nhat":"20/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TamHoaThepGiaCong","ten_ncc":"Doanh nghiệp tư nhân Tám Hoa","ten_vat_tu":"Thép tấm 10ly","dvt":"Kg","khoiluong_luy_ke":3303.11,"gia_tri_luy_ke_truoc_thue":46243636.0,"den_dot":1,"ngay_cap_nhat":"05/05/2026","dvt_nguon":"hstt"},{"thau_phu":"TV","ma_ncc":"TamHoaThepGiaCong","ten_ncc":"Doanh nghiệp tư nhân Tám Hoa","ten_vat_tu":"Thép tấm 12(1.5m*6.0m)","dvt":"Kg","khoiluong_luy_ke":9633.96,"gia_tri_luy_ke_truoc_thue":146436365.0,"den_dot":7,"ngay_cap_nhat":"27/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TanHiep","ten_ncc":"Công ty TNHH Thương mại Vật liệu Xây dựng Tân Hiệp","ten_vat_tu":"Gạch lát 400x400 đỏ (Viglacera A1 Hạ Long)","dvt":"Thùng","khoiluong_luy_ke":590.0,"gia_tri_luy_ke_truoc_thue":64462963.0,"den_dot":1,"ngay_cap_nhat":"30/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TanPhat","ten_ncc":"Công ty TNHH Thiết bị điện và Vật tư Tấn Phát","ten_vat_tu":"Cáp đồng trần C240","dvt":"Kg","khoiluong_luy_ke":2007.0,"gia_tri_luy_ke_truoc_thue":824262858.0,"den_dot":2,"ngay_cap_nhat":"28/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TanPhat","ten_ncc":"Công ty TNHH Thiết bị điện và Vật tư Tấn Phát","ten_vat_tu":"Vận chuyển","dvt":"Chuyến","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":10070000.0,"den_dot":2,"ngay_cap_nhat":"28/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TruongThinh","ten_ncc":"Công ty Cổ phần Xây dựng Trường Thịnh","ten_vat_tu":"Chi phí phát sinh do thay đổi phương án vận chuyển","dvt":"Chuyến","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":46000000.0,"den_dot":1,"ngay_cap_nhat":"30/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TruongThinh","ten_ncc":"Công ty Cổ phần Xây dựng Trường Thịnh","ten_vat_tu":"Tấm PRODECKSD mạ kẽm 75-200-600 dày 1.27mm BMT","dvt":"M2","khoiluong_luy_ke":3158.55,"gia_tri_luy_ke_truoc_thue":1626653250.0,"den_dot":1,"ngay_cap_nhat":"30/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TueLam","ten_ncc":"Công ty TNHH Thương mại Xây dựng Tuệ Lâm","ten_vat_tu":"Co 90 25 HDPE PN16","dvt":"Cái","khoiluong_luy_ke":10.0,"gia_tri_luy_ke_truoc_thue":98000.0,"den_dot":1,"ngay_cap_nhat":"10/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TueLam","ten_ncc":"Công ty TNHH Thương mại Xây dựng Tuệ Lâm","ten_vat_tu":"Co sừng 110","dvt":"Cái","khoiluong_luy_ke":58.0,"gia_tri_luy_ke_truoc_thue":27608000.0,"den_dot":3,"ngay_cap_nhat":"09/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TueLam","ten_ncc":"Công ty TNHH Thương mại Xây dựng Tuệ Lâm","ten_vat_tu":"Co sừng 160","dvt":"Cái","khoiluong_luy_ke":40.0,"gia_tri_luy_ke_truoc_thue":29860000.0,"den_dot":3,"ngay_cap_nhat":"09/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TueLam","ten_ncc":"Công ty TNHH Thương mại Xây dựng Tuệ Lâm","ten_vat_tu":"Co sừng 200","dvt":"Cái","khoiluong_luy_ke":24.0,"gia_tri_luy_ke_truoc_thue":22476000.0,"den_dot":3,"ngay_cap_nhat":"09/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TueLam","ten_ncc":"Công ty TNHH Thương mại Xây dựng Tuệ Lâm","ten_vat_tu":"Keo dán ống 500gr BM","dvt":"lon","khoiluong_luy_ke":56.0,"gia_tri_luy_ke_truoc_thue":3500000.0,"den_dot":1,"ngay_cap_nhat":"10/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TueLam","ten_ncc":"Công ty TNHH Thương mại Xây dựng Tuệ Lâm","ten_vat_tu":"Khâu răng ngoài 25 x 3/4\" HDPE vặn răng","dvt":"Cái","khoiluong_luy_ke":4.0,"gia_tri_luy_ke_truoc_thue":59200.0,"den_dot":1,"ngay_cap_nhat":"10/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TueLam","ten_ncc":"Công ty TNHH Thương mại Xây dựng Tuệ Lâm","ten_vat_tu":"Nối 25 HDPE vặn răng","dvt":"Cái","khoiluong_luy_ke":10.0,"gia_tri_luy_ke_truoc_thue":245000.0,"den_dot":1,"ngay_cap_nhat":"10/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TueLam","ten_ncc":"Công ty TNHH Thương mại Xây dựng Tuệ Lâm","ten_vat_tu":"Tee 25 HDPE vặn răng","dvt":"Cái","khoiluong_luy_ke":10.0,"gia_tri_luy_ke_truoc_thue":347000.0,"den_dot":1,"ngay_cap_nhat":"10/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TueLam","ten_ncc":"Công ty TNHH Thương mại Xây dựng Tuệ Lâm","ten_vat_tu":"Tee 40-25 HDPE vặn răng","dvt":"Cái","khoiluong_luy_ke":4.0,"gia_tri_luy_ke_truoc_thue":384000.0,"den_dot":1,"ngay_cap_nhat":"10/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TueLam","ten_ncc":"Công ty TNHH Thương mại Xây dựng Tuệ Lâm","ten_vat_tu":"Van PP 2 đầu rắc co 25 x 25 HDPE","dvt":"Cái","khoiluong_luy_ke":10.0,"gia_tri_luy_ke_truoc_thue":891000.0,"den_dot":1,"ngay_cap_nhat":"10/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TueLam","ten_ncc":"Công ty TNHH Thương mại Xây dựng Tuệ Lâm","ten_vat_tu":"Đồng hồ nước DN20","dvt":"Cái","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":1416000.0,"den_dot":1,"ngay_cap_nhat":"10/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TueLam","ten_ncc":"Công ty TNHH Thương mại Xây dựng Tuệ Lâm","ten_vat_tu":"Ống HDPE 25 x 2.0 PN12.5","dvt":"Mét","khoiluong_luy_ke":500.0,"gia_tri_luy_ke_truoc_thue":6400000.0,"den_dot":1,"ngay_cap_nhat":"10/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"TueLam","ten_ncc":"Công ty TNHH Thương mại Xây dựng Tuệ Lâm","ten_vat_tu":"Ống nhựa PVC lưới dẻo 25mm x 50m (14.0kg) HS","dvt":"cuộn","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":749300.0,"den_dot":1,"ngay_cap_nhat":"10/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép V50x50x6lyx6m (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":2808.5,"gia_tri_luy_ke_truoc_thue":101495869.0,"den_dot":7,"ngay_cap_nhat":"06/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép V65x65x6lyx6m (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":416.04,"gia_tri_luy_ke_truoc_thue":14409961.0,"den_dot":2,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép gân D10x11.7m (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":209.784198,"gia_tri_luy_ke_truoc_thue":6996513.0,"den_dot":1,"ngay_cap_nhat":"11/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép thanh tròn các loại (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":353.6,"gia_tri_luy_ke_truoc_thue":16245433.0,"den_dot":7,"ngay_cap_nhat":"06/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép tấm 12ly (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":180.96,"gia_tri_luy_ke_truoc_thue":7333404.0,"den_dot":7,"ngay_cap_nhat":"06/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép tấm 4ly (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":4366.0,"gia_tri_luy_ke_truoc_thue":142750736.0,"den_dot":1,"ngay_cap_nhat":"11/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép tấm 6ly (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":876.29,"gia_tri_luy_ke_truoc_thue":30090331.0,"den_dot":7,"ngay_cap_nhat":"06/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép tấm 8ly (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":106.526937,"gia_tri_luy_ke_truoc_thue":3715016.0,"den_dot":7,"ngay_cap_nhat":"06/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép tấm gia công theo yêu cầu (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":362.0,"gia_tri_luy_ke_truoc_thue":15813554.0,"den_dot":5,"ngay_cap_nhat":"21/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"TV","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép tấm gân 8ly (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":2583.3,"gia_tri_luy_ke_truoc_thue":104688233.0,"den_dot":7,"ngay_cap_nhat":"06/11/2026","dvt_nguon":"danh_muc"}]},"VD":{"ten":"Công ty CP Đầu tư phát triển Bạch Đằng Viễn Đông","so_dong":293,"vat_tu":[{"thau_phu":"VD","ma_ncc":"AnThinh","ten_ncc":"Công ty TNHH Vật liệu Xây dựng và Xây dựng An Thịnh","ten_vat_tu":"Cát vàng","dvt":"m3","khoiluong_luy_ke":350.0,"gia_tri_luy_ke_truoc_thue":152727348.0,"den_dot":10,"ngay_cap_nhat":"20/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"AnThinh","ten_ncc":"Công ty TNHH Vật liệu Xây dựng và Xây dựng An Thịnh","ten_vat_tu":"Kẽm buộc","dvt":"kg","khoiluong_luy_ke":3000.0,"gia_tri_luy_ke_truoc_thue":59999091.0,"den_dot":4,"ngay_cap_nhat":"28/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"AnThinh","ten_ncc":"Công ty TNHH Vật liệu Xây dựng và Xây dựng An Thịnh","ten_vat_tu":"Thép phi 10","dvt":"cây","khoiluong_luy_ke":35.4773,"gia_tri_luy_ke_truoc_thue":3929490.0,"den_dot":9,"ngay_cap_nhat":"10/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"AnThinh","ten_ncc":"Công ty TNHH Vật liệu Xây dựng và Xây dựng An Thịnh","ten_vat_tu":"Thép phi 6","dvt":"kg","khoiluong_luy_ke":895.764,"gia_tri_luy_ke_truoc_thue":14438327.0,"den_dot":10,"ngay_cap_nhat":"20/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"AnThinh","ten_ncc":"Công ty TNHH Vật liệu Xây dựng và Xây dựng An Thịnh","ten_vat_tu":"Thép phi 8","dvt":"kg","khoiluong_luy_ke":905.294,"gia_tri_luy_ke_truoc_thue":14411308.0,"den_dot":10,"ngay_cap_nhat":"20/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"AnThinh","ten_ncc":"Công ty TNHH Vật liệu Xây dựng và Xây dựng An Thịnh","ten_vat_tu":"Xi măng","dvt":"bao","khoiluong_luy_ke":2320.0,"gia_tri_luy_ke_truoc_thue":185463404.0,"den_dot":10,"ngay_cap_nhat":"20/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"AnThinh","ten_ncc":"Công ty TNHH Vật liệu Xây dựng và Xây dựng An Thịnh","ten_vat_tu":"Đá 1x2","dvt":"m3","khoiluong_luy_ke":12.0,"gia_tri_luy_ke_truoc_thue":11881818.0,"den_dot":10,"ngay_cap_nhat":"20/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"ChauThoi","ten_ncc":"Công ty Cổ phần Bê tông 620 Châu Thới","ten_vat_tu":"Cọc vuông BTCT 35x35 (cm)","dvt":"md","khoiluong_luy_ke":4504.0,"gia_tri_luy_ke_truoc_thue":3738320000.0,"den_dot":3,"ngay_cap_nhat":"23/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"ChauThoi","ten_ncc":"Công ty Cổ phần Bê tông 620 Châu Thới","ten_vat_tu":"Mối nối cọc 35x35 (cm): 4x(250x250x12)mm","dvt":"mối nối","khoiluong_luy_ke":160.0,"gia_tri_luy_ke_truoc_thue":75200000.0,"den_dot":3,"ngay_cap_nhat":"23/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"CongHieu","ten_ncc":"Công ty TNHH Thương mại và Sản xuất Cơ khí Công Hiếu","ten_vat_tu":"Bit song dau duong","dvt":"Cái","khoiluong_luy_ke":8550.0,"gia_tri_luy_ke_truoc_thue":49083327.0,"den_dot":1,"ngay_cap_nhat":"15/07/2026","dvt_nguon":"hstt"},{"thau_phu":"VD","ma_ncc":"DangLe","ten_ncc":"Công ty TNHH Xây dựng Đăng Lê","ten_vat_tu":"Gạch block 20 - KT: 19 x 19 x 39cm","dvt":"Viên","khoiluong_luy_ke":26250.0,"gia_tri_luy_ke_truoc_thue":522569445.0,"den_dot":17,"ngay_cap_nhat":"28/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DangLe","ten_ncc":"Công ty TNHH Xây dựng Đăng Lê","ten_vat_tu":"Gạch thẻ - KT: 4 x 8 x 18cm","dvt":"Viên","khoiluong_luy_ke":28500.0,"gia_tri_luy_ke_truoc_thue":46444443.0,"den_dot":14,"ngay_cap_nhat":"15/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DangLe","ten_ncc":"Công ty TNHH Xây dựng Đăng Lê","ten_vat_tu":"Gạch ống KT: 8 x 8 x 18cm","dvt":"Viên","khoiluong_luy_ke":30000.0,"gia_tri_luy_ke_truoc_thue":62085557.0,"den_dot":16,"ngay_cap_nhat":"13/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DatViet","ten_ncc":"Công ty TNHH Đạt Việt Plywood","ten_vat_tu":"Ván ép phủ phim 1220 x 2440 x 18mm","dvt":"Tấm","khoiluong_luy_ke":1100.0,"gia_tri_luy_ke_truoc_thue":489100000.0,"den_dot":6,"ngay_cap_nhat":"01/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"32GRHS30A - Cầu dao tự ngắt khi rò dòng và quá tải 32GRhS 30A","dvt":"Cái","khoiluong_luy_ke":40.0,"gia_tri_luy_ke_truoc_thue":10600000.0,"den_dot":3,"ngay_cap_nhat":"24/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"32GRHS30A - Cầu dao tự ngắt khi rò dòng và quá tải 32GRhS 30mA 30A","dvt":"Cái","khoiluong_luy_ke":30.0,"gia_tri_luy_ke_truoc_thue":7950000.0,"den_dot":2,"ngay_cap_nhat":"17/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"4621X1.2 - Tủ 400x600x210x1.2","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":950000.0,"den_dot":2,"ngay_cap_nhat":"17/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"4625X1.2 - Tủ 400x600x250x1.2","dvt":"Cái","khoiluong_luy_ke":6.0,"gia_tri_luy_ke_truoc_thue":7500000.0,"den_dot":3,"ngay_cap_nhat":"24/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"ABN104C4P100 - Cầu dao điện tự động ABN 104C 100A","dvt":"Cái","khoiluong_luy_ke":5.0,"gia_tri_luy_ke_truoc_thue":10500000.0,"den_dot":3,"ngay_cap_nhat":"24/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"ABN104C4P100 - áp tô mát (cầu dao điện tự động) ABN 104C 100A","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2100000.0,"den_dot":2,"ngay_cap_nhat":"17/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"ABN204C4P150 - Cầu dao điện ABN 204C 150A","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2100000.0,"den_dot":3,"ngay_cap_nhat":"24/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"ABN204C4P150 - Áp tô mát (cầu dao điện tự động) ABN 204C 150A","dvt":"Cái","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":4200000.0,"den_dot":2,"ngay_cap_nhat":"17/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"CVV1.5X3L - Cáp điện Lion - CVV 3x1.5 - 300/500V","dvt":"Mét","khoiluong_luy_ke":800.0,"gia_tri_luy_ke_truoc_thue":23800000.0,"den_dot":4,"ngay_cap_nhat":"06/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"CVV10X4L - Dây, cáp điện CVV 4x10 - 0.6/1kV","dvt":"Mét","khoiluong_luy_ke":500.0,"gia_tri_luy_ke_truoc_thue":102500000.0,"den_dot":2,"ngay_cap_nhat":"17/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"CVV4.0X3L - Cáp điện Lion - CVV 3x4 - 300/500V","dvt":"Mét","khoiluong_luy_ke":100.0,"gia_tri_luy_ke_truoc_thue":6100000.0,"den_dot":2,"ngay_cap_nhat":"17/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Cầu chì sứ (20cái/hộp)","dvt":"Hộp","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":250000.0,"den_dot":2,"ngay_cap_nhat":"17/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Cầu chì tép (10cái/hộp)","dvt":"Hộp","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":1000000.0,"den_dot":2,"ngay_cap_nhat":"17/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Cầu đấu nối điện: HYT-1003","dvt":"Cái","khoiluong_luy_ke":3.0,"gia_tri_luy_ke_truoc_thue":450000.0,"den_dot":4,"ngay_cap_nhat":"06/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Dây cáp điện CVV 2.5 mm² x 3C","dvt":"Mét","khoiluong_luy_ke":400.0,"gia_tri_luy_ke_truoc_thue":20000000.0,"den_dot":3,"ngay_cap_nhat":"24/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"F013-6ECO - Phích cắm di động PCE 16A 3P 230V, 6H, IP44","dvt":"Cái","khoiluong_luy_ke":20.0,"gia_tri_luy_ke_truoc_thue":1134000.0,"den_dot":2,"ngay_cap_nhat":"17/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"F213-6ECO - ổ cắm nối PCE 16A 3P 230V 6H IP44","dvt":"Cái","khoiluong_luy_ke":20.0,"gia_tri_luy_ke_truoc_thue":1610000.0,"den_dot":2,"ngay_cap_nhat":"17/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"ME-43 - CTĐT 3 pha 1 giá 3x5(100)A, 3x220/380V-3x230/400V, CCX1","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":3500000.0,"den_dot":2,"ngay_cap_nhat":"17/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"MPN2-013 - Phích cắm công nghiệp 2P+E 16A IP44","dvt":"Cái","khoiluong_luy_ke":30.0,"gia_tri_luy_ke_truoc_thue":3150000.0,"den_dot":3,"ngay_cap_nhat":"24/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"MPN2-113 - Ổ cắm công nghiệp gắn nổi 2P+E 16A IP44","dvt":"Cái","khoiluong_luy_ke":30.0,"gia_tri_luy_ke_truoc_thue":3750000.0,"den_dot":3,"ngay_cap_nhat":"24/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Mũi khoan tháp","dvt":"Cái","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":300000.0,"den_dot":3,"ngay_cap_nhat":"24/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Phích cắm công nghiệp 3 chấu 16A TYPE-013","dvt":"Cái","khoiluong_luy_ke":40.0,"gia_tri_luy_ke_truoc_thue":4200000.0,"den_dot":4,"ngay_cap_nhat":"06/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"TFP30/40 - ống gân xoắn OSPEN 30/40","dvt":"Mét","khoiluong_luy_ke":500.0,"gia_tri_luy_ke_truoc_thue":7000000.0,"den_dot":2,"ngay_cap_nhat":"17/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"TFP65/85 - Ống gân xoắn OSPEN 65/85","dvt":"Mét","khoiluong_luy_ke":100.0,"gia_tri_luy_ke_truoc_thue":3600000.0,"den_dot":5,"ngay_cap_nhat":"24/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Đèn báo pha","dvt":"Cái","khoiluong_luy_ke":9.0,"gia_tri_luy_ke_truoc_thue":450000.0,"den_dot":3,"ngay_cap_nhat":"24/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Đèn pha 200W, model EST-TGD5054-200W 220V 6500K, hiệu EST, mới 100%","dvt":"Cái","khoiluong_luy_ke":20.0,"gia_tri_luy_ke_truoc_thue":19200000.0,"den_dot":3,"ngay_cap_nhat":"24/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Đèn pha 200W, model EST-TGD7070-200W 220V 6500K, hiệu EST, mới 100%","dvt":"Cái","khoiluong_luy_ke":40.0,"gia_tri_luy_ke_truoc_thue":38400000.0,"den_dot":1,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Đầu cos bít SC10","dvt":"Cái","khoiluong_luy_ke":150.0,"gia_tri_luy_ke_truoc_thue":600000.0,"den_dot":4,"ngay_cap_nhat":"06/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Đầu cos bít SC25","dvt":"Cái","khoiluong_luy_ke":150.0,"gia_tri_luy_ke_truoc_thue":1050000.0,"den_dot":4,"ngay_cap_nhat":"06/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Đế + cầu chì","dvt":"Bộ","khoiluong_luy_ke":18.0,"gia_tri_luy_ke_truoc_thue":900000.0,"den_dot":3,"ngay_cap_nhat":"24/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Ổ cắm di động công nghiệp 3 chấu 16A TYPE-213","dvt":"Cái","khoiluong_luy_ke":30.0,"gia_tri_luy_ke_truoc_thue":3750000.0,"den_dot":4,"ngay_cap_nhat":"06/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Ổ cắm nổi công nghiệp 3 chấu 16A TYPE-113","dvt":"Cái","khoiluong_luy_ke":30.0,"gia_tri_luy_ke_truoc_thue":3750000.0,"den_dot":4,"ngay_cap_nhat":"06/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"Ecotherms","ten_ncc":"Công ty cổ phần Ecotherms","ten_vat_tu":"Tấm cách nhiệt ECO XPS Foam TT36Kg/m3 (600x1200x50)mm","dvt":"Tấm","khoiluong_luy_ke":1100.0,"gia_tri_luy_ke_truoc_thue":88704000.0,"den_dot":2,"ngay_cap_nhat":"11/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"GPSVN","ten_ncc":"Công ty TNHH GPS Việt Nam","ten_vat_tu":"Erostick 3mm cat (Mang chong tham kho nong)","dvt":"M2","khoiluong_luy_ke":780.0,"gia_tri_luy_ke_truoc_thue":92820000.0,"den_dot":6,"ngay_cap_nhat":"22/10/2026","dvt_nguon":"hstt"},{"thau_phu":"VD","ma_ncc":"GPSVN","ten_ncc":"Công ty TNHH GPS Việt Nam","ten_vat_tu":"GPS Filler 2.5cm (Cao su ky thuat chen khe co gian)","dvt":"Tấm","khoiluong_luy_ke":250.0,"gia_tri_luy_ke_truoc_thue":144500000.0,"den_dot":2,"ngay_cap_nhat":"10/09/2026","dvt_nguon":"hstt"},{"thau_phu":"VD","ma_ncc":"GPSVN","ten_ncc":"Công ty TNHH GPS Việt Nam","ten_vat_tu":"GPS Grout M60 (Vua rot khong co ngot goc xi mang mac 60)","dvt":"Kg","khoiluong_luy_ke":2500.0,"gia_tri_luy_ke_truoc_thue":21250000.0,"den_dot":5,"ngay_cap_nhat":"16/10/2026","dvt_nguon":"hstt"},{"thau_phu":"VD","ma_ncc":"GPSVN","ten_ncc":"Công ty TNHH GPS Việt Nam","ten_vat_tu":"GPS Membrane (Mang nhu tuong chong tham va dan hoi goc bitum)","dvt":"Kg","khoiluong_luy_ke":640.0,"gia_tri_luy_ke_truoc_thue":26880000.0,"den_dot":6,"ngay_cap_nhat":"22/10/2026","dvt_nguon":"hstt"},{"thau_phu":"VD","ma_ncc":"GPSVN","ten_ncc":"Công ty TNHH GPS Việt Nam","ten_vat_tu":"Van chuyen","dvt":"Chuyến","khoiluong_luy_ke":4.0,"gia_tri_luy_ke_truoc_thue":21731200.0,"den_dot":6,"ngay_cap_nhat":"22/10/2026","dvt_nguon":"hstt"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bê tông C10R28 độ sụt 12±2","dvt":"m³","khoiluong_luy_ke":409.5,"gia_tri_luy_ke_truoc_thue":810810000.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bê tông C21R28 độ sụt 12±2","dvt":"m³","khoiluong_luy_ke":829.5,"gia_tri_luy_ke_truoc_thue":1725360000.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bê tông C28R28 độ sụt 12±2","dvt":"m³","khoiluong_luy_ke":2633.6,"gia_tri_luy_ke_truoc_thue":5741248000.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bê tông C28R7 độ sụt 12±2","dvt":"m³","khoiluong_luy_ke":160.0,"gia_tri_luy_ke_truoc_thue":363200000.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bù vận chuyển","dvt":"chuyến","khoiluong_luy_ke":72.0,"gia_tri_luy_ke_truoc_thue":40000032.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm bê tông cần (cột, dầm) (tính theo ca)","dvt":"ca","khoiluong_luy_ke":4.0,"gia_tri_luy_ke_truoc_thue":16280000.0,"den_dot":3,"ngay_cap_nhat":"31/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm bê tông cần (sàn, móng)","dvt":"m³","khoiluong_luy_ke":506.0,"gia_tri_luy_ke_truoc_thue":66792000.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm bê tông cần (sàn, móng) (tính theo ca)","dvt":"ca","khoiluong_luy_ke":5.0,"gia_tri_luy_ke_truoc_thue":19250000.0,"den_dot":3,"ngay_cap_nhat":"31/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (hố ga, đường ống 70m) (tính theo ca)","dvt":"ca","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":4930000.0,"den_dot":2,"ngay_cap_nhat":"31/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (hố ga, đường ống 81m) (tính theo ca)","dvt":"ca","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":5370000.0,"den_dot":2,"ngay_cap_nhat":"31/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (móng, đường ống 70m)","dvt":"ca","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":4430000.0,"den_dot":1,"ngay_cap_nhat":"30/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (mương, đường ống 50m)","dvt":"m³","khoiluong_luy_ke":28.5,"gia_tri_luy_ke_truoc_thue":4845000.0,"den_dot":3,"ngay_cap_nhat":"31/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (mương, đường ống 60m)","dvt":"m³","khoiluong_luy_ke":189.5,"gia_tri_luy_ke_truoc_thue":34489000.0,"den_dot":3,"ngay_cap_nhat":"31/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (nền, đường ống 0 - 50m)","dvt":"m³","khoiluong_luy_ke":125.0,"gia_tri_luy_ke_truoc_thue":19750000.0,"den_dot":1,"ngay_cap_nhat":"30/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (nền, đường ống 0 - 50m) (tính theo ca)","dvt":"ca","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":4490000.0,"den_dot":1,"ngay_cap_nhat":"30/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (nền, đường ống 45m) (tính theo ca)","dvt":"ca","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":3990000.0,"den_dot":2,"ngay_cap_nhat":"31/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (nền, đường ống 50m) (tính theo ca)","dvt":"ca","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":3990000.0,"den_dot":3,"ngay_cap_nhat":"31/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (nền, đường ống 70m) (tính theo ca)","dvt":"ca","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":4430000.0,"den_dot":2,"ngay_cap_nhat":"31/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (sàn cao 19.5m, đường ống 50m)","dvt":"m³","khoiluong_luy_ke":55.0,"gia_tri_luy_ke_truoc_thue":9350000.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (sàn, đường ống 50m) (tính theo ca)","dvt":"ca","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":3990000.0,"den_dot":3,"ngay_cap_nhat":"31/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (sàn, đường ống 60m)","dvt":"m³","khoiluong_luy_ke":141.0,"gia_tri_luy_ke_truoc_thue":23970000.0,"den_dot":3,"ngay_cap_nhat":"31/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (sàn, đường ống 60m) (tính theo ca)","dvt":"ca","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":4210000.0,"den_dot":3,"ngay_cap_nhat":"31/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bơm ngang (sàn, đường ống 70m)","dvt":"m³","khoiluong_luy_ke":44.0,"gia_tri_luy_ke_truoc_thue":8008000.0,"den_dot":2,"ngay_cap_nhat":"31/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Chuyển chân bơm","dvt":"lần","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":805000.0,"den_dot":1,"ngay_cap_nhat":"30/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Hoãn ca bơm","dvt":"ca","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2484000.0,"den_dot":1,"ngay_cap_nhat":"30/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Rời ca bơm","dvt":"ca","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":3990000.0,"den_dot":1,"ngay_cap_nhat":"30/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HoaiThanh","ten_ncc":"Công ty TNHH MTV Vật liệu Xây dựng và Xây dựng Hoài Thanh","ten_vat_tu":"Cát Vàng","dvt":"m3","khoiluong_luy_ke":303.5,"gia_tri_luy_ke_truoc_thue":132755431.0,"den_dot":10,"ngay_cap_nhat":"11/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HoaiThanh","ten_ncc":"Công ty TNHH MTV Vật liệu Xây dựng và Xây dựng Hoài Thanh","ten_vat_tu":"Kẽm buộc","dvt":"kg","khoiluong_luy_ke":2000.0,"gia_tri_luy_ke_truoc_thue":39090000.0,"den_dot":5,"ngay_cap_nhat":"02/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HoaiThanh","ten_ncc":"Công ty TNHH MTV Vật liệu Xây dựng và Xây dựng Hoài Thanh","ten_vat_tu":"Thép D6","dvt":"kg","khoiluong_luy_ke":616.438,"gia_tri_luy_ke_truoc_thue":10233364.0,"den_dot":10,"ngay_cap_nhat":"11/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HoaiThanh","ten_ncc":"Công ty TNHH MTV Vật liệu Xây dựng và Xây dựng Hoài Thanh","ten_vat_tu":"Thép D8","dvt":"kg","khoiluong_luy_ke":800.0,"gia_tri_luy_ke_truoc_thue":13090909.0,"den_dot":4,"ngay_cap_nhat":"08/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HoaiThanh","ten_ncc":"Công ty TNHH MTV Vật liệu Xây dựng và Xây dựng Hoài Thanh","ten_vat_tu":"Xi măng","dvt":"bao","khoiluong_luy_ke":1836.0,"gia_tri_luy_ke_truoc_thue":145425167.0,"den_dot":10,"ngay_cap_nhat":"11/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HoaiThanh","ten_ncc":"Công ty TNHH MTV Vật liệu Xây dựng và Xây dựng Hoài Thanh","ten_vat_tu":"Đá 0x4","dvt":"m3","khoiluong_luy_ke":90.0,"gia_tri_luy_ke_truoc_thue":75272727.0,"den_dot":2,"ngay_cap_nhat":"08/05/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HoaiThanh","ten_ncc":"Công ty TNHH MTV Vật liệu Xây dựng và Xây dựng Hoài Thanh","ten_vat_tu":"Đá 1x2","dvt":"m3","khoiluong_luy_ke":2.5,"gia_tri_luy_ke_truoc_thue":2272727.0,"den_dot":4,"ngay_cap_nhat":"08/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HoaiThanh","ten_ncc":"Công ty TNHH MTV Vật liệu Xây dựng và Xây dựng Hoài Thanh","ten_vat_tu":"Đá mi","dvt":"m3","khoiluong_luy_ke":20.0,"gia_tri_luy_ke_truoc_thue":17272727.0,"den_dot":4,"ngay_cap_nhat":"08/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Dau bit phun PVC-U ISO DN 110 PN6","dvt":"Cái","khoiluong_luy_ke":400.0,"gia_tri_luy_ke_truoc_thue":9424000.0,"den_dot":14,"ngay_cap_nhat":"25/11/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"VD","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Dau bit phun PVC-U ISO DN 160 PN6","dvt":"Cái","khoiluong_luy_ke":300.0,"gia_tri_luy_ke_truoc_thue":17670000.0,"den_dot":9,"ngay_cap_nhat":"15/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"VD","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Keo dan PVC-U 1000gr(co choi)","dvt":"Hộp","khoiluong_luy_ke":30.0,"gia_tri_luy_ke_truoc_thue":4930500.0,"den_dot":4,"ngay_cap_nhat":"07/08/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"VD","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Ong PVC-U he met(ISO) DN 110 x 2.7mm PN5 - 4m","dvt":"Mét","khoiluong_luy_ke":80.0,"gia_tri_luy_ke_truoc_thue":6695600.0,"den_dot":14,"ngay_cap_nhat":"25/11/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"VD","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Ong PVC-U he met(ISO) DN 110 x 4.2mm PN8 - 4m","dvt":"Mét","khoiluong_luy_ke":1660.0,"gia_tri_luy_ke_truoc_thue":197184000.0,"den_dot":3,"ngay_cap_nhat":"27/07/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"VD","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Ong PVC-U he met(ISO) DN 160 x 6.2mm PN8 - 4m","dvt":"Mét","khoiluong_luy_ke":660.0,"gia_tri_luy_ke_truoc_thue":151441600.0,"den_dot":3,"ngay_cap_nhat":"27/07/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"VD","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Ong PVC-U he met(ISO) DN 200 x 3.9mm PN4 - 4m","dvt":"Mét","khoiluong_luy_ke":1056.0,"gia_tri_luy_ke_truoc_thue":232742400.0,"den_dot":14,"ngay_cap_nhat":"25/11/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"VD","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Ong PVC-U he met(ISO) DN 200 x 7.7mm PN8 - 4m","dvt":"Mét","khoiluong_luy_ke":1340.0,"gia_tri_luy_ke_truoc_thue":476366400.0,"den_dot":3,"ngay_cap_nhat":"27/07/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"VD","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Ong PVC-U he met(ISO) DN 21 x 1.2mm PN10 - 4m","dvt":"Mét","khoiluong_luy_ke":200.0,"gia_tri_luy_ke_truoc_thue":1634000.0,"den_dot":9,"ngay_cap_nhat":"15/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"VD","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Ong PVC-U he met(ISO) DN 60 x 2.3mm PN8 - 4m","dvt":"Mét","khoiluong_luy_ke":72.0,"gia_tri_luy_ke_truoc_thue":2654080.0,"den_dot":3,"ngay_cap_nhat":"27/07/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"VD","ma_ncc":"LinhPhuong","ten_ncc":"Công ty TNHH MTV TM DV Linh Phượng","ten_vat_tu":"Gạch block - KT: 10 x 19 x 39cm","dvt":"Viên","khoiluong_luy_ke":4200.0,"gia_tri_luy_ke_truoc_thue":57298607.0,"den_dot":8,"ngay_cap_nhat":"19/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"LinhPhuong","ten_ncc":"Công ty TNHH MTV TM DV Linh Phượng","ten_vat_tu":"Gạch block - KT: 19 x 19 x 39cm","dvt":"Viên","khoiluong_luy_ke":22575.0,"gia_tri_luy_ke_truoc_thue":418576394.0,"den_dot":8,"ngay_cap_nhat":"19/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"LinhPhuong","ten_ncc":"Công ty TNHH MTV TM DV Linh Phượng","ten_vat_tu":"Gạch thẻ - KT: 4 x 8 x 18cm","dvt":"Viên","khoiluong_luy_ke":7920.0,"gia_tri_luy_ke_truoc_thue":13933333.0,"den_dot":2,"ngay_cap_nhat":"31/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"LinhPhuong","ten_ncc":"Công ty TNHH MTV TM DV Linh Phượng","ten_vat_tu":"Gạch ống KT: 8 x 8 x 18cm","dvt":"Viên","khoiluong_luy_ke":24192.0,"gia_tri_luy_ke_truoc_thue":53000000.0,"den_dot":8,"ngay_cap_nhat":"19/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NganNam","ten_ncc":"Công ty TNHH Xây dựng Sản xuất Thương mại Dịch vụ Phát triển Ngàn Năm","ten_vat_tu":"Cuoc van chuyen hang giao cong trinh HD thay the","dvt":"Chuyến","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":1000000.0,"den_dot":2,"ngay_cap_nhat":"13/07/2026","dvt_nguon":"hstt"},{"thau_phu":"VD","ma_ncc":"NganNam","ten_ncc":"Công ty TNHH Xây dựng Sản xuất Thương mại Dịch vụ Phát triển Ngàn Năm","ten_vat_tu":"Keo 724 CEMENT (946ML/QT)","dvt":"Lon","khoiluong_luy_ke":12.0,"gia_tri_luy_ke_truoc_thue":10805400.0,"den_dot":2,"ngay_cap_nhat":"13/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NganNam","ten_ncc":"Công ty TNHH Xây dựng Sản xuất Thương mại Dịch vụ Phát triển Ngàn Năm","ten_vat_tu":"Keo hoat dong be mat ong nhua PVC/CPVC Bailey P1050 mau tim 946ml","dvt":"Lon","khoiluong_luy_ke":12.0,"gia_tri_luy_ke_truoc_thue":4896000.0,"den_dot":2,"ngay_cap_nhat":"13/07/2026","dvt_nguon":"hstt"},{"thau_phu":"VD","ma_ncc":"NganNam","ten_ncc":"Công ty TNHH Xây dựng Sản xuất Thương mại Dịch vụ Phát triển Ngàn Năm","ten_vat_tu":"Noi thang CPVC SCH800 DN150_ 6\"","dvt":"Cái","khoiluong_luy_ke":20.0,"gia_tri_luy_ke_truoc_thue":20000000.0,"den_dot":2,"ngay_cap_nhat":"13/07/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"VD","ma_ncc":"NganNam","ten_ncc":"Công ty TNHH Xây dựng Sản xuất Thương mại Dịch vụ Phát triển Ngàn Năm","ten_vat_tu":"Ong CPVC SCH40: DN150_6","dvt":"Mét","khoiluong_luy_ke":222.0,"gia_tri_luy_ke_truoc_thue":316350000.0,"den_dot":1,"ngay_cap_nhat":"09/07/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Bơm ly tâm, loại đặt chìm dưới nước, cửa hút: 4 inch, công suất: 2.2 kW, model: WQD45-7-1.1S, hiệu: FUKIYAMA, hoạt động bằng điện 220V 50Hz, mới 100%","dvt":"Cái","khoiluong_luy_ke":4.0,"gia_tri_luy_ke_truoc_thue":17430000.0,"den_dot":1,"ngay_cap_nhat":"08/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Bơm nước Super 1.5hp","dvt":"Cái","khoiluong_luy_ke":4.0,"gia_tri_luy_ke_truoc_thue":12875926.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Bơm đặt chìm dưới nước, hiệu: FUKIYAMA, model: 2DK-20, điện 220V-50Hz, công suất: 3 HP","dvt":"Cái ","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2625000.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Bơm đặt chìm dưới nước, hiệu: FUKIYAMA, model: 2DK-20, điện 220V-50Hz, công suất: 3 HP, mới 100%","dvt":"Cái ","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2344444.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Bồn đứng thấp 2000 lít màu xanh dương (New)","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":5900000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"BỘ DỤNG CỤ TOLSEN 15141 24 MÓN","dvt":"Bộ","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2900000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Chất bịt kín, bọt nở Apollo Foam - Straw","dvt":"Chai ","khoiluong_luy_ke":48.0,"gia_tri_luy_ke_truoc_thue":4608000.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Chất kết dính đi từ Silicone Apollo acrylic A100","dvt":"Chai ","khoiluong_luy_ke":250.0,"gia_tri_luy_ke_truoc_thue":9975000.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"CÂY HÀN HASOON 25","dvt":"cây","khoiluong_luy_ke":200.0,"gia_tri_luy_ke_truoc_thue":17600000.0,"den_dot":2,"ngay_cap_nhat":"23/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Cọ lăn Việt Mỹ 21 cm","dvt":"Cây","khoiluong_luy_ke":50.0,"gia_tri_luy_ke_truoc_thue":875000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Dây bơm bùn 5m, phụ kiện của máy bơm bùn, hiệu: Fuki","dvt":"Cái ","khoiluong_luy_ke":6.0,"gia_tri_luy_ke_truoc_thue":6220000.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Dây bơm bùn 5m, phụ kiện của máy bơm bùn, hiệu: Fuki, mới 100%","dvt":"Cái ","khoiluong_luy_ke":5.0,"gia_tri_luy_ke_truoc_thue":3250000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Dây bơm bùn 5m, phụ kiện của máy bơm bùn, hiệu:Fuki","dvt":"dây","khoiluong_luy_ke":3.0,"gia_tri_luy_ke_truoc_thue":5700000.0,"den_dot":2,"ngay_cap_nhat":"23/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Dây bơm bùn 6m, phụ kiện của máy bơm bùn, hiệu: Fuki, mới 100%","dvt":"Cái","khoiluong_luy_ke":4.0,"gia_tri_luy_ke_truoc_thue":6200000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Dây bơm nước của máy bơm nước áp lực cao, chất liệu: PVC, 8.5mm x 15m, hiệu: FUKIYAMA, mới 100%","dvt":"Sợi ","khoiluong_luy_ke":10.0,"gia_tri_luy_ke_truoc_thue":2407407.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Dây đầm rung 35mm x 4m, phụ kiện của máy đầm rung loại cầm tay, hiệu: Fuki, mới 100%","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":650000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Dây đầm rung 45mm x 6m, phụ kiện của máy đầm rung loại cầm tay, hiệu: Fuki","dvt":"Cái ","khoiluong_luy_ke":6.0,"gia_tri_luy_ke_truoc_thue":10680000.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Dây đầm rung 45mm x 6m, phụ kiện của máy đầm rung loại cầm tay, hiệu: Fuki, mới 100%","dvt":"Cái ","khoiluong_luy_ke":6.0,"gia_tri_luy_ke_truoc_thue":10680000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Dây đầm rung 60mm x 6m, dây của máy đầm, hiệu Fuki, mới 100%","dvt":"Sợi ","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":2037037.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Dầu nhờn Ramax Extra 20W50 SL 1L Quart (1thùng 20 bình)","dvt":"Lít","khoiluong_luy_ke":30.0,"gia_tri_luy_ke_truoc_thue":3600000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Giàn giáo","dvt":"Bộ","khoiluong_luy_ke":16.0,"gia_tri_luy_ke_truoc_thue":1520000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Găng tay BHLĐ ngắn 1 lớp","dvt":"Đôi","khoiluong_luy_ke":10.0,"gia_tri_luy_ke_truoc_thue":400000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Lưới xây tô 1x3m","dvt":"Cuộn","khoiluong_luy_ke":150.0,"gia_tri_luy_ke_truoc_thue":9900000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Lưỡi cưa gỗ MEIFENG 180*60T (2024CQ-24004)","dvt":"cái","khoiluong_luy_ke":3.0,"gia_tri_luy_ke_truoc_thue":960000.0,"den_dot":2,"ngay_cap_nhat":"23/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Motor dùi rung BT ZN70 - 1,5kw/220V điện","dvt":"Cái","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":4725000.0,"den_dot":1,"ngay_cap_nhat":"08/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"MÁY BƠM TJSW 1100","dvt":"Cái ","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":3455557.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Màng công trình PE","dvt":"kg","khoiluong_luy_ke":20.0,"gia_tri_luy_ke_truoc_thue":7600000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy Nổ ZH1133 ND","dvt":"Máy ","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":59600000.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy bơm nước SPW 1100- A16, 220V-1100W","dvt":"cái","khoiluong_luy_ke":3.0,"gia_tri_luy_ke_truoc_thue":10050000.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy bơm nước SPW 1500- A19, 220V-1500W","dvt":"Cái ","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":3490000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy bơm nước cao áp Hồng Ký Super 1.5HP HKP-D-19-25-1.1","dvt":"Cái ","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2190000.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy cưa gỗ 6185","dvt":"cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":3975000.0,"den_dot":2,"ngay_cap_nhat":"23/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy cưa gỗ cầm tay 7013","dvt":"cái","khoiluong_luy_ke":4.0,"gia_tri_luy_ke_truoc_thue":9000000.0,"den_dot":2,"ngay_cap_nhat":"23/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy cưa đĩa(185mm) Makita 5806B","dvt":"Cái","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":6010909.0,"den_dot":1,"ngay_cap_nhat":"08/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy cắt kim loại đặt cố định hiệu Dekton, Model: DK-255B","dvt":"Cái ","khoiluong_luy_ke":4.0,"gia_tri_luy_ke_truoc_thue":6933333.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy cắt sắt GCO230 - 0601B560K0","dvt":"cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":4550000.0,"den_dot":2,"ngay_cap_nhat":"23/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy cắt sắt(355MM) Makita - M2403B","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":4410000.0,"den_dot":1,"ngay_cap_nhat":"08/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy cắt sắt(355mm) Makita M2401B","dvt":"cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":4550000.0,"den_dot":2,"ngay_cap_nhat":"23/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy hàn MMA200I","dvt":"Cái","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":5120000.0,"den_dot":1,"ngay_cap_nhat":"08/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy hàn hồ quang kim loại MMA415CL","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":5900000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy hàn que dùng điện ZX7-300 E","dvt":"Cái","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":20258148.0,"den_dot":1,"ngay_cap_nhat":"08/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy khoan 13li Bosch GSB550-06011A15K0","dvt":"Cái ","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2500000.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy khoan búa cầm tay không chổi than hoạt động bằng Pin ( không kèm Pin và sạc) mod: 5213, điện áp 21V, hiệu Drama, Mới 100%","dvt":"Chiếc","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":1855636.0,"den_dot":1,"ngay_cap_nhat":"08/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy khoan cầm tay hoạt động bằng pin, hiệu DEKTON, model M21-RH2603XPRO, màu olive","dvt":"Cái ","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2660000.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy khoan đa năng(26mm) Makita HR2670X5","dvt":"cái","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":8600000.0,"den_dot":2,"ngay_cap_nhat":"23/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy khoan đá loại cố định hiệu DCA AZZ250 cs 3800W","dvt":"Cái ","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":12750000.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy khoan động lực GSB 600","dvt":"Cái ","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":1388889.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy mài cầm tay 1002A","dvt":"Cái","khoiluong_luy_ke":15.0,"gia_tri_luy_ke_truoc_thue":8199589.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy mài cầm tay 1086A","dvt":"cái","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":3900000.0,"den_dot":2,"ngay_cap_nhat":"23/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy mài cầm tay hoạt động bằng động cơ điện 1080","dvt":"Cái","khoiluong_luy_ke":40.0,"gia_tri_luy_ke_truoc_thue":12000000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy mài góc GWS 7-100T","dvt":"Cái ","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":2900000.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy mài góc(100MM/540W/Công tắc đuôi) Makita-M0910B","dvt":"Cái ","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":1450926.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy mài góc(100mm). Model: GA4030","dvt":"Cái","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":3045000.0,"den_dot":1,"ngay_cap_nhat":"08/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy mài góc(100mm/840w/ công tắc trượt). Model:9556HN","dvt":"Cái","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":3200000.0,"den_dot":1,"ngay_cap_nhat":"08/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy thổi bụi (khí) cầm tay hoạt động bằng pin hiệu DEKTON; Model: M21-TL600M, màu xanh","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":682500.0,"den_dot":1,"ngay_cap_nhat":"08/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy uốn thép có bánh xe di chuyển hiệu TV kí hiệu GF25 , đủ phụ kiện","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":14700000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy xịt rửa áp lực cao BT391","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":11979630.0,"den_dot":1,"ngay_cap_nhat":"08/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy xịt rửa áp lực cao BT3918","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":15500000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy đầm cóc loại cầm tay, hiệu: Fuki, model: HCD100, lực đầm: 20kN, gồm động cơ điện 220V 50Hz","dvt":"Cái","khoiluong_luy_ke":3.0,"gia_tri_luy_ke_truoc_thue":14640741.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy đầm cóc loại cầm tay, hiệu: Fuki, model: RM80, công suất: 7.5HP, gồm động cơ xăng, hàng mới 100%","dvt":"Cái ","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":10800000.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy đục bê tông cầm tay 8268G","dvt":"Cái ","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":4600000.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy đục bê tông cầm tay BT8079A","dvt":"Cái","khoiluong_luy_ke":3.0,"gia_tri_luy_ke_truoc_thue":10910000.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy đục bê tông cầm tay CLA8010","dvt":"cái","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":5200000.0,"den_dot":2,"ngay_cap_nhat":"23/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy đục bê tông hiệu BTEC BT0810A","dvt":"Cái","khoiluong_luy_ke":3.0,"gia_tri_luy_ke_truoc_thue":6699259.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Mũi khoan bê tông đường kính lớn 180x350mm, hiệu DongCheng","dvt":"Cái","khoiluong_luy_ke":3.0,"gia_tri_luy_ke_truoc_thue":4050000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Mũi khoan ống - Hiệu TPC - Kích thước: 108x350mm","dvt":"Mũi ","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":862607.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Mũi khoan ống hiệu TPC 168x350mm","dvt":"Mũi ","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":1152593.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Mũi khoan ống hiệu TPC 220x350mm","dvt":"Mũi ","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":1237393.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Mũi khoan ống hiệu TPC 245x350mm","dvt":"Mũi ","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2100185.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Mặt nạ hàn đội đầu","dvt":"Cái","khoiluong_luy_ke":10.0,"gia_tri_luy_ke_truoc_thue":620000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Mốp xốp cách nhiệt","dvt":"m3 ","khoiluong_luy_ke":6.21,"gia_tri_luy_ke_truoc_thue":3800000.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Sửa chữa máy xăng SHIRUKU: Thay chụp gió + chụp dựt","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":1111111.0,"den_dot":5,"ngay_cap_nhat":"23/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Sửa chữa quấn motor bơm chìm rác thải SPW","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":1111111.0,"den_dot":5,"ngay_cap_nhat":"23/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Sửa chữa thay bộ đầm cóc PRO","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":1481481.0,"den_dot":5,"ngay_cap_nhat":"23/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Sửa chữa thay đạn đầu bơm FUKI (6 lần)","dvt":"Cái","khoiluong_luy_ke":6.0,"gia_tri_luy_ke_truoc_thue":3000000.0,"den_dot":5,"ngay_cap_nhat":"23/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Sửa chữa đầm bàn SHIRUKU: Làm hơi + Pittong + thay nhớt","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":1481481.0,"den_dot":5,"ngay_cap_nhat":"23/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Sửa chữa đầm bàn SHIRUKU: Thay dây coro + thay nhớt","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2222222.0,"den_dot":5,"ngay_cap_nhat":"23/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Sửa chữa đầm bàn SHIRUKU: Thay nhớt + bình xăng con","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2037037.0,"den_dot":5,"ngay_cap_nhat":"23/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Sửa chữa đầm cóc FUKI: Thay nhớt + làm hơi pittong","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":884556.0,"den_dot":5,"ngay_cap_nhat":"23/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Thiết bị đo độ đường thẳng trên tường bằng tia laser dùng trong xây dựng, Model: TYK12LS","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":1890000.0,"den_dot":1,"ngay_cap_nhat":"08/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Thiết bị đo độ đường thẳng trên tường bằng tia laser dùng trong xây dựng, Model: TYK5LP , hiệu TOYOKO","dvt":"Cái","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":3400000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Thép dây mạ kẽm 3.0mm","dvt":"kg ","khoiluong_luy_ke":111.95,"gia_tri_luy_ke_truoc_thue":2800000.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Thép dây mạ kẽm 3.5mm","dvt":"kg","khoiluong_luy_ke":150.0,"gia_tri_luy_ke_truoc_thue":5600100.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Thép mạ kẽm","dvt":"kg ","khoiluong_luy_ke":80.49,"gia_tri_luy_ke_truoc_thue":1950000.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Thước gạt dài 2m, phụ kiện của máy đầm thước cầm tay, bằng thép","dvt":"Cái ","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":1050000.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Thước gạt dài 3m, phụ kiện của máy đầm thước cầm tay, bằng thép","dvt":"Cái ","khoiluong_luy_ke":3.0,"gia_tri_luy_ke_truoc_thue":4800000.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Thước gạt dài 3m, phụ kiện của máy đầm thước cầm tay, bằng thép, hàng mới 100%","dvt":"Cái ","khoiluong_luy_ke":3.0,"gia_tri_luy_ke_truoc_thue":3611111.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Tôn xốp PU dày 0.5","dvt":"m","khoiluong_luy_ke":40.33,"gia_tri_luy_ke_truoc_thue":7600000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Tời điện treo, model:LES-S230, (dạng hệ tời bánh răng đơn giản), sức tải 230kg, TSKT 220V/1300W, 1 pha 50/60Hz, hiệu Super Fuki","dvt":"Máy","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":5800000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Vít Tole sắt 25 50Kg","dvt":"Kg ","khoiluong_luy_ke":50.0,"gia_tri_luy_ke_truoc_thue":3141817.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Vít Tole sắt 50 20Kg","dvt":"Kg ","khoiluong_luy_ke":20.0,"gia_tri_luy_ke_truoc_thue":1492360.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Vít đã ren bằng thép có vòng đệm VT50( 4.8mm*50mm)","dvt":"kg","khoiluong_luy_ke":30.0,"gia_tri_luy_ke_truoc_thue":2920000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Xe rùa XR.N063.020.BH76358020.02","dvt":"Chiếc ","khoiluong_luy_ke":3.0,"gia_tri_luy_ke_truoc_thue":2040000.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Xe rùa XR.N063.020.BH76358020.06","dvt":"Chiếc ","khoiluong_luy_ke":3.0,"gia_tri_luy_ke_truoc_thue":2040000.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Xe rùa XR.N065.020.BH76358020.06","dvt":"Chiếc ","khoiluong_luy_ke":4.0,"gia_tri_luy_ke_truoc_thue":2797037.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Đinh Vít Tôn Sắt 12#X1\"","dvt":"kg","khoiluong_luy_ke":30.0,"gia_tri_luy_ke_truoc_thue":1899982.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Đinh thép 5P","dvt":"kg","khoiluong_luy_ke":100.0,"gia_tri_luy_ke_truoc_thue":4500000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Đá cắt Meifeng DC 355GC","dvt":"cái","khoiluong_luy_ke":20.0,"gia_tri_luy_ke_truoc_thue":1600000.0,"den_dot":2,"ngay_cap_nhat":"23/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Đá cắt T41-107x1.2x16 WA 46 RBF inox xanh","dvt":"Viên ","khoiluong_luy_ke":1000.0,"gia_tri_luy_ke_truoc_thue":4200000.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Đá cắt T41-125x1.2x22 WA46 PBF inox xanh","dvt":"Viên ","khoiluong_luy_ke":2000.0,"gia_tri_luy_ke_truoc_thue":15000000.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Đá cắt T41-125x1.2x22WA46 PBF inox xanh","dvt":"Viên ","khoiluong_luy_ke":300.0,"gia_tri_luy_ke_truoc_thue":1680000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Đá cắt T41-180x2x22 WA46 PBF inox xanh","dvt":"Viên ","khoiluong_luy_ke":1000.0,"gia_tri_luy_ke_truoc_thue":19500000.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Đá cắt T41-355x3x25.4WA 30 PBF inox xanh","dvt":"Viên","khoiluong_luy_ke":60.0,"gia_tri_luy_ke_truoc_thue":4500000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Đá mài T27-125x6x22 A24 QBF xanh","dvt":"Viên ","khoiluong_luy_ke":1000.0,"gia_tri_luy_ke_truoc_thue":13500000.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Động cơ nổ chạy bằng xăng( đốt trong kiểu Piston) nhãn hiệu: SHIRUKU, ký hiệu: GX200, công suất: 6.5HP","dvt":"Cái","khoiluong_luy_ke":6.0,"gia_tri_luy_ke_truoc_thue":33000000.0,"den_dot":1,"ngay_cap_nhat":"08/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Động cơ nổ chạy bằng xăng( đốt trong kiểu Piston) nhãn hiệu: SHIRUKU, ký hiệu: GX200, công suất:6.5HP","dvt":"cái","khoiluong_luy_ke":4.0,"gia_tri_luy_ke_truoc_thue":29000000.0,"den_dot":2,"ngay_cap_nhat":"23/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Động cơ điện 1 pha. Hiệu Hoàng Anh, model HA1.1kw -1450v/p","dvt":"Cái","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":16324074.0,"den_dot":1,"ngay_cap_nhat":"08/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Ống cao su lưu hóa đã được gia cố với vật liệu dệt, có kèm phụ kiện ghép nối loại phi 50mm, dài 5,7m -5,9m","dvt":"Cái ","khoiluong_luy_ke":100.0,"gia_tri_luy_ke_truoc_thue":22222222.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Ống cao su lưu hóa đã được gia cố với vật liệu dệt,có kèm phụ kiện ghép nối loại phi 50mm, dài 3,7m-3,9m","dvt":"Cái ","khoiluong_luy_ke":50.0,"gia_tri_luy_ke_truoc_thue":10879630.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Ống dẫn hơi bằng nhựa PVC và sợi cotton hiệu BGA BGA8.5WG5","dvt":"Cái ","khoiluong_luy_ke":10.0,"gia_tri_luy_ke_truoc_thue":3703704.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Ống ruột gà âm tường Ø 25 (HDPE)","dvt":"Cuộn","khoiluong_luy_ke":10.0,"gia_tri_luy_ke_truoc_thue":1420000.0,"den_dot":7,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"NgocThanhNam","ten_ncc":"Công ty TNHH SX TM DV Ngọc Thành Nam","ten_vat_tu":"Thép cây D10 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":9500.0,"gia_tri_luy_ke_truoc_thue":156750000.0,"den_dot":3,"ngay_cap_nhat":"11/05/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"VD","ma_ncc":"NgocThanhNam","ten_ncc":"Công ty TNHH SX TM DV Ngọc Thành Nam","ten_vat_tu":"Thép cây D16 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":25917.0,"gia_tri_luy_ke_truoc_thue":427630500.0,"den_dot":3,"ngay_cap_nhat":"11/05/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"VD","ma_ncc":"NgocThanhNam","ten_ncc":"Công ty TNHH SX TM DV Ngọc Thành Nam","ten_vat_tu":"Thép cây D20 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":31471.0,"gia_tri_luy_ke_truoc_thue":519271500.0,"den_dot":3,"ngay_cap_nhat":"11/05/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"VD","ma_ncc":"NgocThanhNam","ten_ncc":"Công ty TNHH SX TM DV Ngọc Thành Nam","ten_vat_tu":"Thép cây D25 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":10451.0,"gia_tri_luy_ke_truoc_thue":172441500.0,"den_dot":3,"ngay_cap_nhat":"11/05/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"VD","ma_ncc":"NhanLuat","ten_ncc":"Công ty cổ phần thép Nhân Luật Miền Nam","ten_vat_tu":"Thép cuộn D6 CB240T (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":1000.0,"gia_tri_luy_ke_truoc_thue":15490000.0,"den_dot":2,"ngay_cap_nhat":"11/05/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"VD","ma_ncc":"NhanLuat","ten_ncc":"Công ty cổ phần thép Nhân Luật Miền Nam","ten_vat_tu":"Thép cây D10 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":16000.0,"gia_tri_luy_ke_truoc_thue":247840000.0,"den_dot":2,"ngay_cap_nhat":"11/05/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"VD","ma_ncc":"NhanLuat","ten_ncc":"Công ty cổ phần thép Nhân Luật Miền Nam","ten_vat_tu":"Thép cây D12 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":1392.0,"gia_tri_luy_ke_truoc_thue":21562080.0,"den_dot":2,"ngay_cap_nhat":"11/05/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"VD","ma_ncc":"NhanLuat","ten_ncc":"Công ty cổ phần thép Nhân Luật Miền Nam","ten_vat_tu":"Thép cây D16 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":7988.0,"gia_tri_luy_ke_truoc_thue":122216400.0,"den_dot":2,"ngay_cap_nhat":"11/05/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"VD","ma_ncc":"NhanLuat","ten_ncc":"Công ty cổ phần thép Nhân Luật Miền Nam","ten_vat_tu":"Thép cây D20 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":6994.0,"gia_tri_luy_ke_truoc_thue":107008200.0,"den_dot":2,"ngay_cap_nhat":"11/05/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"VD","ma_ncc":"NhatTien","ten_ncc":"Công ty cổ phần thép Nhật Tiến","ten_vat_tu":"Thép cuộn D6 CB240T (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":2072.0,"gia_tri_luy_ke_truoc_thue":31908800.0,"den_dot":4,"ngay_cap_nhat":"01/07/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"VD","ma_ncc":"NhatTien","ten_ncc":"Công ty cổ phần thép Nhật Tiến","ten_vat_tu":"Thép cây D10 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":83010.0,"gia_tri_luy_ke_truoc_thue":1250580600.0,"den_dot":7,"ngay_cap_nhat":"31/07/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"VD","ma_ncc":"NhatTien","ten_ncc":"Công ty cổ phần thép Nhật Tiến","ten_vat_tu":"Thép cây D12 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":4499.0,"gia_tri_luy_ke_truoc_thue":66584870.0,"den_dot":6,"ngay_cap_nhat":"24/07/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"VD","ma_ncc":"NhatTien","ten_ncc":"Công ty cổ phần thép Nhật Tiến","ten_vat_tu":"Thép cây D16 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":60006.0,"gia_tri_luy_ke_truoc_thue":891689160.0,"den_dot":4,"ngay_cap_nhat":"01/07/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"VD","ma_ncc":"NhatTien","ten_ncc":"Công ty cổ phần thép Nhật Tiến","ten_vat_tu":"Thép cây D20 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":35632.0,"gia_tri_luy_ke_truoc_thue":527689090.0,"den_dot":6,"ngay_cap_nhat":"24/07/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"VD","ma_ncc":"NhatTien","ten_ncc":"Công ty cổ phần thép Nhật Tiến","ten_vat_tu":"Thép cây D25 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":35045.0,"gia_tri_luy_ke_truoc_thue":518964650.0,"den_dot":6,"ngay_cap_nhat":"24/07/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"VD","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Băng cản nước Sika Waterbar V-20 VN","dvt":"Mét","khoiluong_luy_ke":280.0,"gia_tri_luy_ke_truoc_thue":57780000.0,"den_dot":9,"ngay_cap_nhat":"05/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Chất ngăn nước Sikaproof membrane","dvt":"Kg","khoiluong_luy_ke":60.0,"gia_tri_luy_ke_truoc_thue":4020000.0,"den_dot":2,"ngay_cap_nhat":"29/04/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Chất tẩy gỉ B05","dvt":"Lít","khoiluong_luy_ke":20.0,"gia_tri_luy_ke_truoc_thue":1480000.0,"den_dot":2,"ngay_cap_nhat":"29/04/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Keo Hilti HIT-RE 500 V4","dvt":"Tuýp","khoiluong_luy_ke":55.0,"gia_tri_luy_ke_truoc_thue":55500000.0,"den_dot":8,"ngay_cap_nhat":"01/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Lớp phủ sàn Sikafloor Chapdur Grey 25kg","dvt":"Kg","khoiluong_luy_ke":25000.0,"gia_tri_luy_ke_truoc_thue":169000000.0,"den_dot":13,"ngay_cap_nhat":"25/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Phụ gia bê tông chống thấm Sika Latex 25L","dvt":"Lít","khoiluong_luy_ke":625.0,"gia_tri_luy_ke_truoc_thue":54112500.0,"den_dot":9,"ngay_cap_nhat":"05/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Sikadur 31CF","dvt":"Kg","khoiluong_luy_ke":19.2,"gia_tri_luy_ke_truoc_thue":4396800.0,"den_dot":4,"ngay_cap_nhat":"11/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Sikafloor 2 Syntop 1 VN","dvt":"Kg","khoiluong_luy_ke":11000.0,"gia_tri_luy_ke_truoc_thue":171963200.0,"den_dot":12,"ngay_cap_nhat":"22/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Súng bơm keo Hilti","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2544500.0,"den_dot":2,"ngay_cap_nhat":"29/04/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Vữa rót Sikagrout 214-11","dvt":"Kg","khoiluong_luy_ke":375.0,"gia_tri_luy_ke_truoc_thue":5062500.0,"den_dot":2,"ngay_cap_nhat":"29/04/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"SieuViet","ten_ncc":"CÔNG TY TNHH MÁY XÂY DỰNG TỰ ĐỘNG SIÊU VIỆT","ten_vat_tu":"Cước vận chuyển (Hồ Chí Minh - Sóc Trăng)","dvt":"Chuyến","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2000000.0,"den_dot":1,"ngay_cap_nhat":"15/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"SieuViet","ten_ncc":"CÔNG TY TNHH MÁY XÂY DỰNG TỰ ĐỘNG SIÊU VIỆT","ten_vat_tu":"Dầu nhờn Castrol CRB TurboMax 20W50 CI4/209L","dvt":"Phuy","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":16000000.0,"den_dot":1,"ngay_cap_nhat":"15/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"SieuViet","ten_ncc":"CÔNG TY TNHH MÁY XÂY DỰNG TỰ ĐỘNG SIÊU VIỆT","ten_vat_tu":"Xe lu rung Mikasa MRH-601DS (đã qua sử dụng)","dvt":"Chiếc","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":102000000.0,"den_dot":1,"ngay_cap_nhat":"15/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"SonPhucChau","ten_ncc":"Công ty TNHH Thương mại và Xây lắp Phúc Châu","ten_vat_tu":"Bù cước vận chuyển từ Đồng Nai đi Sóc Trăng (TP Cần Thơ)","dvt":"Chuyến","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":8983500.0,"den_dot":3,"ngay_cap_nhat":"11/11/2026","dvt_nguon":"hstt"},{"thau_phu":"VD","ma_ncc":"SonPhucChau","ten_ncc":"Công ty TNHH Thương mại và Xây lắp Phúc Châu","ten_vat_tu":"Bột trét Interior Skimcoat (BD) 40Kg","dvt":"Bao","khoiluong_luy_ke":10000.0,"gia_tri_luy_ke_truoc_thue":57500000.0,"den_dot":3,"ngay_cap_nhat":"11/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"SongThin","ten_ncc":"Công ty TNHH Thương mại Song Thìn","ten_vat_tu":"Thép cuộn D6 CB240T (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":2320.0,"gia_tri_luy_ke_truoc_thue":35960000.0,"den_dot":1,"ngay_cap_nhat":"10/08/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"VD","ma_ncc":"SongThin","ten_ncc":"Công ty TNHH Thương mại Song Thìn","ten_vat_tu":"Thép cây D10 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":146110.0,"gia_tri_luy_ke_truoc_thue":2248188200.0,"den_dot":16,"ngay_cap_nhat":"23/11/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"VD","ma_ncc":"SongThin","ten_ncc":"Công ty TNHH Thương mại Song Thìn","ten_vat_tu":"Thép cây D12 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":89766.0,"gia_tri_luy_ke_truoc_thue":1348817320.0,"den_dot":10,"ngay_cap_nhat":"28/09/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"VD","ma_ncc":"SongThin","ten_ncc":"Công ty TNHH Thương mại Song Thìn","ten_vat_tu":"Thép cây D16 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":216102.0,"gia_tri_luy_ke_truoc_thue":3244496950.0,"den_dot":10,"ngay_cap_nhat":"28/09/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"VD","ma_ncc":"SongThin","ten_ncc":"Công ty TNHH Thương mại Song Thìn","ten_vat_tu":"Thép cây D20 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":16588.0,"gia_tri_luy_ke_truoc_thue":251978650.0,"den_dot":13,"ngay_cap_nhat":"19/10/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"VD","ma_ncc":"TamHoaPhat","ten_ncc":"Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát","ten_vat_tu":"Mâm giàn giáo mạ kẽm dùng cho giáo H 1,7m","dvt":"cái","khoiluong_luy_ke":4200.0,"gia_tri_luy_ke_truoc_thue":953500000.0,"den_dot":32,"ngay_cap_nhat":"16/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"TamHoaThepGiaCong","ten_ncc":"Doanh nghiệp tư nhân Tám Hoa","ten_vat_tu":"Thép hình I200 x 100","dvt":"Kg","khoiluong_luy_ke":693.119,"gia_tri_luy_ke_truoc_thue":12545455.0,"den_dot":2,"ngay_cap_nhat":"29/05/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"TamHoaThepGiaCong","ten_ncc":"Doanh nghiệp tư nhân Tám Hoa","ten_vat_tu":"Thép hình I250x125","dvt":"Kg","khoiluong_luy_ke":1505.084,"gia_tri_luy_ke_truoc_thue":26640000.0,"den_dot":2,"ngay_cap_nhat":"29/05/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"TamHoaThepGiaCong","ten_ncc":"Doanh nghiệp tư nhân Tám Hoa","ten_vat_tu":"Thép lá mạ kẽm","dvt":"Kg","khoiluong_luy_ke":2386.8,"gia_tri_luy_ke_truoc_thue":47272727.0,"den_dot":9,"ngay_cap_nhat":"12/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"TamHoaThepGiaCong","ten_ncc":"Doanh nghiệp tư nhân Tám Hoa","ten_vat_tu":"Thép tấm","dvt":"Kg","khoiluong_luy_ke":9379.197,"gia_tri_luy_ke_truoc_thue":147534530.0,"den_dot":11,"ngay_cap_nhat":"10/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"TamHoaThepGiaCong","ten_ncc":"Doanh nghiệp tư nhân Tám Hoa","ten_vat_tu":"Thép tấm 6ly(2.0x6.0)","dvt":"Kg","khoiluong_luy_ke":1056.33,"gia_tri_luy_ke_truoc_thue":15000000.0,"den_dot":9,"ngay_cap_nhat":"12/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"TamHoaThepGiaCong","ten_ncc":"Doanh nghiệp tư nhân Tám Hoa","ten_vat_tu":"Thép tấm 8ly(2.0x6.0)","dvt":"Kg","khoiluong_luy_ke":5970.422,"gia_tri_luy_ke_truoc_thue":84780000.0,"den_dot":4,"ngay_cap_nhat":"01/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"TienAnh","ten_ncc":"Công ty TNHH Thương mại Dịch vụ Sản xuất - Xây dựng Tiến Anh","ten_vat_tu":"Con kê bê tông H7 - 70","dvt":"Viên","khoiluong_luy_ke":8056.0,"gia_tri_luy_ke_truoc_thue":8442688.0,"den_dot":1,"ngay_cap_nhat":"15/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"TienAnh","ten_ncc":"Công ty TNHH Thương mại Dịch vụ Sản xuất - Xây dựng Tiến Anh","ten_vat_tu":"Con kê bê tông H8 - 80","dvt":"Viên","khoiluong_luy_ke":4320.0,"gia_tri_luy_ke_truoc_thue":5330880.0,"den_dot":1,"ngay_cap_nhat":"15/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"TienAnh","ten_ncc":"Công ty TNHH Thương mại Dịch vụ Sản xuất - Xây dựng Tiến Anh","ten_vat_tu":"Con kê bê tông V3 - 25/30","dvt":"Viên","khoiluong_luy_ke":8700.0,"gia_tri_luy_ke_truoc_thue":4028100.0,"den_dot":1,"ngay_cap_nhat":"15/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"TienAnh","ten_ncc":"Công ty TNHH Thương mại Dịch vụ Sản xuất - Xây dựng Tiến Anh","ten_vat_tu":"Con kê bê tông ĐN 35/40/45/50","dvt":"Viên","khoiluong_luy_ke":800.0,"gia_tri_luy_ke_truoc_thue":555200.0,"den_dot":1,"ngay_cap_nhat":"15/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"TienAnh","ten_ncc":"Công ty TNHH Thương mại Dịch vụ Sản xuất - Xây dựng Tiến Anh","ten_vat_tu":"Phí vận chuyển","dvt":"Lần","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2782021.0,"den_dot":1,"ngay_cap_nhat":"15/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"TruongThinh","ten_ncc":"Công ty Cổ phần Xây dựng Trường Thịnh","ten_vat_tu":"Bịt đầu H75","dvt":"Cái","khoiluong_luy_ke":5280.0,"gia_tri_luy_ke_truoc_thue":26400000.0,"den_dot":1,"ngay_cap_nhat":"30/06/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"TruongThinh","ten_ncc":"Công ty Cổ phần Xây dựng Trường Thịnh","ten_vat_tu":"Tấm PRODECKSD mạ kẽm 75-200-600 dày 1.27mm BMT","dvt":"M2","khoiluong_luy_ke":14261.59,"gia_tri_luy_ke_truoc_thue":7344718850.0,"den_dot":3,"ngay_cap_nhat":"05/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"TruongThinh","ten_ncc":"Công ty Cổ phần Xây dựng Trường Thịnh","ten_vat_tu":"Đinh hàn D16x110","dvt":"Bộ","khoiluong_luy_ke":12000.0,"gia_tri_luy_ke_truoc_thue":94800000.0,"den_dot":3,"ngay_cap_nhat":"05/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"TueLam","ten_ncc":"Công ty TNHH Thương mại Xây dựng Tuệ Lâm","ten_vat_tu":"Co sừng 110","dvt":"Cái","khoiluong_luy_ke":242.0,"gia_tri_luy_ke_truoc_thue":115192000.0,"den_dot":3,"ngay_cap_nhat":"09/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"TueLam","ten_ncc":"Công ty TNHH Thương mại Xây dựng Tuệ Lâm","ten_vat_tu":"Co sừng 160","dvt":"Cái","khoiluong_luy_ke":212.0,"gia_tri_luy_ke_truoc_thue":158258000.0,"den_dot":2,"ngay_cap_nhat":"10/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"TueLam","ten_ncc":"Công ty TNHH Thương mại Xây dựng Tuệ Lâm","ten_vat_tu":"Co sừng 200","dvt":"Cái","khoiluong_luy_ke":8.0,"gia_tri_luy_ke_truoc_thue":7492000.0,"den_dot":1,"ngay_cap_nhat":"10/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"TueLam","ten_ncc":"Công ty TNHH Thương mại Xây dựng Tuệ Lâm","ten_vat_tu":"Co sừng 60","dvt":"Cái","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":582600.0,"den_dot":2,"ngay_cap_nhat":"10/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"TueLam","ten_ncc":"Công ty TNHH Thương mại Xây dựng Tuệ Lâm","ten_vat_tu":"Co sừng 90","dvt":"Cái","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":582600.0,"den_dot":2,"ngay_cap_nhat":"10/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép 14mm CB300V (J)","dvt":"Kg","khoiluong_luy_ke":7537.54,"gia_tri_luy_ke_truoc_thue":109219013.0,"den_dot":6,"ngay_cap_nhat":"05/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép 18mm CB300V (J)","dvt":"Kg","khoiluong_luy_ke":4526.02,"gia_tri_luy_ke_truoc_thue":65582024.0,"den_dot":6,"ngay_cap_nhat":"05/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép U120x6m (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":4125.0,"gia_tri_luy_ke_truoc_thue":126140000.0,"den_dot":6,"ngay_cap_nhat":"05/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép V50x50x3lyx6m (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":169.0,"gia_tri_luy_ke_truoc_thue":6570720.0,"den_dot":8,"ngay_cap_nhat":"27/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép V50x50x6lyx6m (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":6556.0,"gia_tri_luy_ke_truoc_thue":241869599.0,"den_dot":7,"ngay_cap_nhat":"06/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép V65x65x6lyx6m (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":8147.56,"gia_tri_luy_ke_truoc_thue":288345418.0,"den_dot":3,"ngay_cap_nhat":"13/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép V90x90x7lyx6m (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":18984.0,"gia_tri_luy_ke_truoc_thue":640690882.0,"den_dot":3,"ngay_cap_nhat":"13/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép gân D10x11.7m (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":3392.8,"gia_tri_luy_ke_truoc_thue":130214573.0,"den_dot":7,"ngay_cap_nhat":"06/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép gân D12x11.7m (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":289.0,"gia_tri_luy_ke_truoc_thue":11403651.0,"den_dot":3,"ngay_cap_nhat":"13/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép thanh tròn các loại (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":459.8,"gia_tri_luy_ke_truoc_thue":30482200.0,"den_dot":7,"ngay_cap_nhat":"06/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép tấm (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":10913.0,"gia_tri_luy_ke_truoc_thue":324716315.0,"den_dot":4,"ngay_cap_nhat":"08/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép tấm 10ly (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":251.2,"gia_tri_luy_ke_truoc_thue":9912101.0,"den_dot":3,"ngay_cap_nhat":"13/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép tấm 12ly (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":5875.34,"gia_tri_luy_ke_truoc_thue":186858701.0,"den_dot":7,"ngay_cap_nhat":"06/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép tấm 16ly (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":1419.96,"gia_tri_luy_ke_truoc_thue":54890277.0,"den_dot":8,"ngay_cap_nhat":"27/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép tấm 20ly (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":8696.68,"gia_tri_luy_ke_truoc_thue":273188261.0,"den_dot":8,"ngay_cap_nhat":"27/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép tấm 25ly (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":345.36,"gia_tri_luy_ke_truoc_thue":13121927.0,"den_dot":6,"ngay_cap_nhat":"05/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép tấm 2ly (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":502.13,"gia_tri_luy_ke_truoc_thue":43474415.0,"den_dot":8,"ngay_cap_nhat":"27/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép tấm 4ly (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":57607.6,"gia_tri_luy_ke_truoc_thue":1748189855.0,"den_dot":6,"ngay_cap_nhat":"05/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép tấm 5ly (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":650.06,"gia_tri_luy_ke_truoc_thue":23161653.0,"den_dot":6,"ngay_cap_nhat":"05/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép tấm 6ly (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":234.24,"gia_tri_luy_ke_truoc_thue":18112140.0,"den_dot":8,"ngay_cap_nhat":"27/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép tấm 8ly (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":18296.5,"gia_tri_luy_ke_truoc_thue":634920542.0,"den_dot":6,"ngay_cap_nhat":"05/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"VD","ma_ncc":"VinaSteel","ten_ncc":"Công ty TNHH TM DV VinaSteel","ten_vat_tu":"Thép tấm gia công theo yêu cầu (Mạ kẽm nhúng nóng)","dvt":"Kg","khoiluong_luy_ke":5034.4,"gia_tri_luy_ke_truoc_thue":211905265.0,"den_dot":6,"ngay_cap_nhat":"05/10/2026","dvt_nguon":"danh_muc"}]},"MT":{"ten":"Công ty CP Xây dựng Phát triển Bạch Đằng Miền Trung","so_dong":109,"vat_tu":[{"thau_phu":"MT","ma_ncc":"AnNam","ten_ncc":"Công ty TNHH Đầu tư Thương mại Dịch vụ An Nam","ten_vat_tu":"Bao PP","dvt":"Cái","khoiluong_luy_ke":1000.0,"gia_tri_luy_ke_truoc_thue":17000000.0,"den_dot":4,"ngay_cap_nhat":"28/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"AnNam","ten_ncc":"Công ty TNHH Đầu tư Thương mại Dịch vụ An Nam","ten_vat_tu":"Da cat 107.1,2.16 xanh","dvt":"Viên","khoiluong_luy_ke":100.0,"gia_tri_luy_ke_truoc_thue":600000.0,"den_dot":3,"ngay_cap_nhat":"10/10/2026","dvt_nguon":"hstt"},{"thau_phu":"MT","ma_ncc":"AnNam","ten_ncc":"Công ty TNHH Đầu tư Thương mại Dịch vụ An Nam","ten_vat_tu":"Dinh CNST45","dvt":"Hộp","khoiluong_luy_ke":120.0,"gia_tri_luy_ke_truoc_thue":3480000.0,"den_dot":3,"ngay_cap_nhat":"10/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"MT","ma_ncc":"AnNam","ten_ncc":"Công ty TNHH Đầu tư Thương mại Dịch vụ An Nam","ten_vat_tu":"Dinh vit san go rang thua","dvt":"Kg","khoiluong_luy_ke":100.0,"gia_tri_luy_ke_truoc_thue":3600000.0,"den_dot":2,"ngay_cap_nhat":"11/08/2026","dvt_nguon":"hstt"},{"thau_phu":"MT","ma_ncc":"AnNam","ten_ncc":"Công ty TNHH Đầu tư Thương mại Dịch vụ An Nam","ten_vat_tu":"Gach be tong vien 45x55x26mm (Con ke be tong NLSG 35/40/45/50)","dvt":"Viên","khoiluong_luy_ke":10000.0,"gia_tri_luy_ke_truoc_thue":23000000.0,"den_dot":3,"ngay_cap_nhat":"10/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"MT","ma_ncc":"AnNam","ten_ncc":"Công ty TNHH Đầu tư Thương mại Dịch vụ An Nam","ten_vat_tu":"Gach be tong vien 65x50x33mm (Con ke be tong NLSG 45/55/60)","dvt":"Viên","khoiluong_luy_ke":2025.0,"gia_tri_luy_ke_truoc_thue":6075000.0,"den_dot":3,"ngay_cap_nhat":"10/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"MT","ma_ncc":"AnNam","ten_ncc":"Công ty TNHH Đầu tư Thương mại Dịch vụ An Nam","ten_vat_tu":"Gach be tong vien 80x55x35mm ( Con ke be tong NLSG 75W)","dvt":"Viên","khoiluong_luy_ke":1024.0,"gia_tri_luy_ke_truoc_thue":3072000.0,"den_dot":3,"ngay_cap_nhat":"10/10/2026","dvt_nguon":"hstt"},{"thau_phu":"MT","ma_ncc":"AnNam","ten_ncc":"Công ty TNHH Đầu tư Thương mại Dịch vụ An Nam","ten_vat_tu":"Gang tay han","dvt":"Đôi","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":350000.0,"den_dot":3,"ngay_cap_nhat":"10/10/2026","dvt_nguon":"hstt"},{"thau_phu":"MT","ma_ncc":"AnNam","ten_ncc":"Công ty TNHH Đầu tư Thương mại Dịch vụ An Nam","ten_vat_tu":"Luoi cua go 110x20mm T30 - 2608644315","dvt":"Cái","khoiluong_luy_ke":5.0,"gia_tri_luy_ke_truoc_thue":725000.0,"den_dot":3,"ngay_cap_nhat":"10/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"MT","ma_ncc":"AnNam","ten_ncc":"Công ty TNHH Đầu tư Thương mại Dịch vụ An Nam","ten_vat_tu":"Mang cong trinh phu phat 4m","dvt":"Cuộn","khoiluong_luy_ke":20.0,"gia_tri_luy_ke_truoc_thue":24000000.0,"den_dot":3,"ngay_cap_nhat":"10/10/2026","dvt_nguon":"hstt"},{"thau_phu":"MT","ma_ncc":"AnNam","ten_ncc":"Công ty TNHH Đầu tư Thương mại Dịch vụ An Nam","ten_vat_tu":"Mang cuon nilon PE","dvt":"Kg","khoiluong_luy_ke":56.1,"gia_tri_luy_ke_truoc_thue":5329500.0,"den_dot":3,"ngay_cap_nhat":"10/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"MT","ma_ncc":"AnNam","ten_ncc":"Công ty TNHH Đầu tư Thương mại Dịch vụ An Nam","ten_vat_tu":"POLISHING ACCESSORY - Dia Xoan KC vang ranh HP 100 ( ACT - Thep Khong Gi ) Moi 100%.","dvt":"Cái","khoiluong_luy_ke":10.0,"gia_tri_luy_ke_truoc_thue":850000.0,"den_dot":3,"ngay_cap_nhat":"10/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"MT","ma_ncc":"AnNam","ten_ncc":"Công ty TNHH Đầu tư Thương mại Dịch vụ An Nam","ten_vat_tu":"Que han KOBE LB5218 - 4.0","dvt":"Kg","khoiluong_luy_ke":380.0,"gia_tri_luy_ke_truoc_thue":23180000.0,"den_dot":4,"ngay_cap_nhat":"28/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"MT","ma_ncc":"AnNam","ten_ncc":"Công ty TNHH Đầu tư Thương mại Dịch vụ An Nam","ten_vat_tu":"Que han Kim Tin KT-6013 E6013-3.2mm","dvt":"Kg","khoiluong_luy_ke":100.0,"gia_tri_luy_ke_truoc_thue":3150000.0,"den_dot":2,"ngay_cap_nhat":"11/08/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"MT","ma_ncc":"AnNam","ten_ncc":"Công ty TNHH Đầu tư Thương mại Dịch vụ An Nam","ten_vat_tu":"Que han Kim Tin KT-6013 E6013-4.0mm","dvt":"Kg","khoiluong_luy_ke":100.0,"gia_tri_luy_ke_truoc_thue":3150000.0,"den_dot":2,"ngay_cap_nhat":"11/08/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"MT","ma_ncc":"AnNam","ten_ncc":"Công ty TNHH Đầu tư Thương mại Dịch vụ An Nam","ten_vat_tu":"Que han sat Kim Tin KT421 D2.5 20kg/thung","dvt":"Kg","khoiluong_luy_ke":20.0,"gia_tri_luy_ke_truoc_thue":660000.0,"den_dot":4,"ngay_cap_nhat":"28/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"MT","ma_ncc":"AnThinh","ten_ncc":"Công ty TNHH Vật liệu Xây dựng và Xây dựng An Thịnh","ten_vat_tu":"Thép phi 10","dvt":"cây","khoiluong_luy_ke":2.55,"gia_tri_luy_ke_truoc_thue":257535.0,"den_dot":1,"ngay_cap_nhat":"25/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"AnThinh","ten_ncc":"Công ty TNHH Vật liệu Xây dựng và Xây dựng An Thịnh","ten_vat_tu":"Đá 0x4","dvt":"m3","khoiluong_luy_ke":15.0,"gia_tri_luy_ke_truoc_thue":11863635.0,"den_dot":1,"ngay_cap_nhat":"25/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DatViet","ten_ncc":"Công ty TNHH Đạt Việt Plywood","ten_vat_tu":"Ván ép phủ phim 1220 x 2440 x 15mm","dvt":"Tấm","khoiluong_luy_ke":400.0,"gia_tri_luy_ke_truoc_thue":164400000.0,"den_dot":7,"ngay_cap_nhat":"28/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DatViet","ten_ncc":"Công ty TNHH Đạt Việt Plywood","ten_vat_tu":"Ván ép phủ phim 1220 x 2440 x 18mm","dvt":"Tấm","khoiluong_luy_ke":200.0,"gia_tri_luy_ke_truoc_thue":90800000.0,"den_dot":4,"ngay_cap_nhat":"18/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"32GRHS30A - Cầu dao tự ngắt khi rò dòng và quá tải 32GRhS 30mA 30A","dvt":"Cái","khoiluong_luy_ke":16.0,"gia_tri_luy_ke_truoc_thue":4240000.0,"den_dot":4,"ngay_cap_nhat":"06/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"4621X1.2 - Tủ 400x600x210x1.2","dvt":"Cái","khoiluong_luy_ke":3.0,"gia_tri_luy_ke_truoc_thue":3750000.0,"den_dot":5,"ngay_cap_nhat":"24/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"6830X1.2 - Tủ 600x800x300x1.2","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2750000.0,"den_dot":4,"ngay_cap_nhat":"06/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"ABN104C4P100 - áp tô mát (cầu dao điện tự động) ABN 104C 100A","dvt":"Cái","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":4200000.0,"den_dot":4,"ngay_cap_nhat":"06/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"ABN204C4P150 - Cầu dao điện ABN 204C 150A","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2100000.0,"den_dot":5,"ngay_cap_nhat":"24/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"ABN204C4P150 - Áp tô mát (cầu dao điện tự động) ABN 204C 150A","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2100000.0,"den_dot":4,"ngay_cap_nhat":"06/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"CVV1.5X3L - Cáp điện Lion - CVV 3x1.5 - 300/500V","dvt":"Mét","khoiluong_luy_ke":400.0,"gia_tri_luy_ke_truoc_thue":11800000.0,"den_dot":6,"ngay_cap_nhat":"05/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"CVV10X4L - Dây, cáp điện CVV 4x10 - 0.6/1kV","dvt":"Mét","khoiluong_luy_ke":200.0,"gia_tri_luy_ke_truoc_thue":38850000.0,"den_dot":4,"ngay_cap_nhat":"06/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Cầu chì sứ (20cái/hộp)","dvt":"Hộp","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":150000.0,"den_dot":4,"ngay_cap_nhat":"06/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Cầu chì tép (10cái/hộp)","dvt":"Hộp","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":300000.0,"den_dot":4,"ngay_cap_nhat":"06/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Dây cáp vặn xoắn ABC 50mm² x 4C","dvt":"Mét","khoiluong_luy_ke":300.0,"gia_tri_luy_ke_truoc_thue":28500000.0,"den_dot":5,"ngay_cap_nhat":"24/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Dây cáp điện CV/LF 1.5 mm²","dvt":"Mét","khoiluong_luy_ke":500.0,"gia_tri_luy_ke_truoc_thue":3925000.0,"den_dot":6,"ngay_cap_nhat":"05/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Dây cáp điện CV/LF 2.5 mm²","dvt":"Mét","khoiluong_luy_ke":200.0,"gia_tri_luy_ke_truoc_thue":2575000.0,"den_dot":6,"ngay_cap_nhat":"05/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"EBN53C30A - Cầu dao tự ngắt khi rò dòng và quá tải EBN 53c 30mA 30A","dvt":"Cái","khoiluong_luy_ke":3.0,"gia_tri_luy_ke_truoc_thue":5850000.0,"den_dot":4,"ngay_cap_nhat":"06/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"L50 - Nối cáp 50 mm²","dvt":"Cái","khoiluong_luy_ke":20.0,"gia_tri_luy_ke_truoc_thue":200000.0,"den_dot":5,"ngay_cap_nhat":"24/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"MPN2-113 - Ổ cắm công nghiệp gắn nổi 2P+E 16A IP44","dvt":"Cái","khoiluong_luy_ke":16.0,"gia_tri_luy_ke_truoc_thue":2000000.0,"den_dot":4,"ngay_cap_nhat":"06/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"MPN2-124 - ổ cắm công nghiệp gắn nổi 3P+E 32A IP44","dvt":"Cái","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":420000.0,"den_dot":4,"ngay_cap_nhat":"06/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Phích cắm công nghiệp 3 chấu 16A TYPE-013","dvt":"Cái","khoiluong_luy_ke":30.0,"gia_tri_luy_ke_truoc_thue":3150000.0,"den_dot":6,"ngay_cap_nhat":"05/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"TFP30/40 - ống gân xoắn OSPEN 30/40","dvt":"Mét","khoiluong_luy_ke":300.0,"gia_tri_luy_ke_truoc_thue":4200000.0,"den_dot":4,"ngay_cap_nhat":"06/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"TFP65/85 - Ống gân xoắn OSPEN 65/85","dvt":"Mét","khoiluong_luy_ke":300.0,"gia_tri_luy_ke_truoc_thue":10800000.0,"den_dot":5,"ngay_cap_nhat":"24/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Đèn báo phi 22 220V","dvt":"Cái","khoiluong_luy_ke":9.0,"gia_tri_luy_ke_truoc_thue":450000.0,"den_dot":4,"ngay_cap_nhat":"06/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Đèn pha 200W, model EST-TGD7070-200W 220V 6500K, hiệu EST, mới 100%","dvt":"Cái","khoiluong_luy_ke":20.0,"gia_tri_luy_ke_truoc_thue":19200000.0,"den_dot":6,"ngay_cap_nhat":"05/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Đầu cos bít SC16","dvt":"Cái","khoiluong_luy_ke":100.0,"gia_tri_luy_ke_truoc_thue":500000.0,"den_dot":4,"ngay_cap_nhat":"06/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"DuongHoang","ten_ncc":"Công ty TNHH Thương mại Kỹ thuật Dương Hoàng","ten_vat_tu":"Ổ cắm di động công nghiệp 3 chấu 16A TYPE-213","dvt":"Cái","khoiluong_luy_ke":30.0,"gia_tri_luy_ke_truoc_thue":3750000.0,"den_dot":6,"ngay_cap_nhat":"05/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"GPS","ten_ncc":"Công ty TNHH GPS Việt Nam","ten_vat_tu":"Miếng xốp cách nhiệt GPS Membrane","dvt":"Tấm","khoiluong_luy_ke":600.0,"gia_tri_luy_ke_truoc_thue":25200000.0,"den_dot":9,"ngay_cap_nhat":"13/08/2026","dvt_nguon":"nguoi_dung_xac_nhan"},{"thau_phu":"MT","ma_ncc":"GPS","ten_ncc":"Công ty TNHH GPS Việt Nam","ten_vat_tu":"Vận chuyển","dvt":"Chuyến","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":3500000.0,"den_dot":9,"ngay_cap_nhat":"13/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"GPSVN","ten_ncc":"Công ty TNHH GPS Việt Nam","ten_vat_tu":"Dao han bang can nuoc","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":1640000.0,"den_dot":4,"ngay_cap_nhat":"12/10/2026","dvt_nguon":"hstt"},{"thau_phu":"MT","ma_ncc":"GPSVN","ten_ncc":"Công ty TNHH GPS Việt Nam","ten_vat_tu":"GPS Waterstop V250 (Bang can nuoc PVC xu ly mach ngung be tong)","dvt":"M","khoiluong_luy_ke":400.0,"gia_tri_luy_ke_truoc_thue":56000000.0,"den_dot":4,"ngay_cap_nhat":"12/10/2026","dvt_nguon":"hstt"},{"thau_phu":"MT","ma_ncc":"GPSVN","ten_ncc":"Công ty TNHH GPS Việt Nam","ten_vat_tu":"Van chuyen","dvt":"Chuyến","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":3500000.0,"den_dot":4,"ngay_cap_nhat":"12/10/2026","dvt_nguon":"hstt"},{"thau_phu":"MT","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bê tông C28R28 độ sụt 12±2","dvt":"m³","khoiluong_luy_ke":9.3,"gia_tri_luy_ke_truoc_thue":20274000.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bê tông C28R7 độ sụt 12±2","dvt":"m³","khoiluong_luy_ke":48.8,"gia_tri_luy_ke_truoc_thue":110776000.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bê tông M150R28 độ sụt 12±2","dvt":"m³","khoiluong_luy_ke":76.0,"gia_tri_luy_ke_truoc_thue":142880000.0,"den_dot":2,"ngay_cap_nhat":"31/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"HaThanh","ten_ncc":"Công ty Cổ phần Bê tông Hà Thanh","ten_vat_tu":"Bù vận chuyển","dvt":"chuyến","khoiluong_luy_ke":9.0,"gia_tri_luy_ke_truoc_thue":5000004.0,"den_dot":4,"ngay_cap_nhat":"30/09/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Dau bit phun PVC-U ISO DN 110 PN6","dvt":"Cái","khoiluong_luy_ke":28.0,"gia_tri_luy_ke_truoc_thue":659680.0,"den_dot":10,"ngay_cap_nhat":"27/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"MT","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Dau bit phun PVC-U ISO DN 200 PN6","dvt":"Cái","khoiluong_luy_ke":40.0,"gia_tri_luy_ke_truoc_thue":5422600.0,"den_dot":10,"ngay_cap_nhat":"27/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"MT","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Ong PVC-U he met(ISO) DN 110 x 2.7mm PN5 - 4m","dvt":"Mét","khoiluong_luy_ke":16.0,"gia_tri_luy_ke_truoc_thue":1339120.0,"den_dot":10,"ngay_cap_nhat":"27/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"MT","ma_ncc":"HungAnh","ten_ncc":"Công ty Cổ phần Kinh doanh dịch vụ Xây dựng Hùng Anh","ten_vat_tu":"Ong PVC-U he met(ISO) DN 200 x 3.9mm PN4 - 4m","dvt":"Mét","khoiluong_luy_ke":3400.0,"gia_tri_luy_ke_truoc_thue":749360000.0,"den_dot":10,"ngay_cap_nhat":"27/10/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Bồn nằm 500 lít màu xanh dương","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2560000.0,"den_dot":8,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Dây đầm rung 60mm x 6m","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2180000.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"suy_ra_may_moc_cung_ncc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Dầu nhờn Ciba Super Gear 140 GL 4L (1Thùng 6 bình)","dvt":"Thùng","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2760000.0,"den_dot":8,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"GĂNG TAY XK CN 12","dvt":"Đôi","khoiluong_luy_ke":4.0,"gia_tri_luy_ke_truoc_thue":500000.0,"den_dot":8,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Lưỡi cắt 255x25x40T","dvt":"Cái ","khoiluong_luy_ke":100.0,"gia_tri_luy_ke_truoc_thue":2636364.0,"den_dot":4,"ngay_cap_nhat":"04/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Motor dùi rung BT ZN70 - 1,5kW/220V","dvt":"Cái","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":5860000.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"danh_muc_gan_giong"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy Cắt Kim Loại Đặt Cố Định hiệu Daken, Model: D-2800","dvt":"Cái","khoiluong_luy_ke":5.0,"gia_tri_luy_ke_truoc_thue":9250000.0,"den_dot":8,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy bơm nước SPW 1100- A16, 220V-1100W","dvt":"cái","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":6600000.0,"den_dot":8,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy bơm nước ly tâm chìm HAITUN QDX10-15-1.1","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":3080000.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"suy_ra_may_moc_cung_ncc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy cưa gỗ cầm tay Fico FC-185A","dvt":"Cái ","khoiluong_luy_ke":2.0,"gia_tri_luy_ke_truoc_thue":3760000.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy cắt kim loại đặt cố định Dekton DK-255B","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":3180000.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"suy_ra_may_moc_cung_ncc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy cắt sắt công nghiệp, model: GQ50, công suất: 4kW, hiệu: Fuki, điện 380V-50Hz, mới 100%","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":23800000.0,"den_dot":8,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy cắt sắt loại để bàn hoạt động bằng động cơ điện BT357A","dvt":"Cái ","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":3600000.0,"den_dot":8,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy cắt sắt thủy lực loại cầm tay, hiệu: FUKI, model: RC20, công suất: 1100W, gồm động cơ điện 220V-50Hz, hàng mới 100%","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":3700000.0,"den_dot":8,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy cắt sắt để bàn BT357A","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":1930000.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"suy_ra_may_moc_cung_ncc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy hàn hồ quang kim loại MMA415CL","dvt":"Cái","khoiluong_luy_ke":4.0,"gia_tri_luy_ke_truoc_thue":23400000.0,"den_dot":8,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy khoan động lực GSB 600","dvt":"Cái ","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2880000.0,"den_dot":3,"ngay_cap_nhat":"06/07/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy uốn sắt công nghiệp, model: GW50, công suất: 4kW, hiệu: Fuki, điện 380V-50Hz, mới 100%","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":18900000.0,"den_dot":8,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy đầm bàn loại cầm tay, model: ZW-10, hiệu Fuki, hoạt động bằng điện 220V-50Hz, công suất: 2200W, mới 100%","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":6500000.0,"den_dot":8,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy đầm cóc loại cầm tay, hiệu: Fuki, model: RM80, công suất: 7.5HP, gồm động cơ xăng, hàng mới 100%","dvt":"Cái ","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":13900000.0,"den_dot":8,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy đầm dùi cầm tay, model: ZN-70, hiệu Fuki, hoạt động bằng điện 220V-50Hz, công suất:1500W, mới 100%","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":3350000.0,"den_dot":8,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy đầm dùi loại cầm tay, model: ZN-90, hiệu Fuki, hoạt động bằng điện 220V-50Hz, công suất: 2200W, mới 100%","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":3350000.0,"den_dot":8,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy đục bê tông cầm tay 8816","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2500000.0,"den_dot":8,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Máy đục bê tông cầm tay BT8079A","dvt":"Cái","khoiluong_luy_ke":3.0,"gia_tri_luy_ke_truoc_thue":13080000.0,"den_dot":8,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"NgocGiau","ten_ncc":"Công ty TNHH Điện máy Xây dựng Ngọc Giàu","ten_vat_tu":"Que hàn thép Gemini GL52 D4.0 20kg/thùng","dvt":"kg","khoiluong_luy_ke":100.0,"gia_tri_luy_ke_truoc_thue":3800000.0,"den_dot":8,"ngay_cap_nhat":"04/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"NhatTien","ten_ncc":"Công ty cổ phần thép Nhật Tiến","ten_vat_tu":"Thép cây D10 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":12994.0,"gia_tri_luy_ke_truoc_thue":195689640.0,"den_dot":3,"ngay_cap_nhat":"20/06/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"MT","ma_ncc":"NhatTien","ten_ncc":"Công ty cổ phần thép Nhật Tiến","ten_vat_tu":"Thép cây D12 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":16623.0,"gia_tri_luy_ke_truoc_thue":247017780.0,"den_dot":3,"ngay_cap_nhat":"20/06/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"MT","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Keo Hilti HIT-RE 500 V4","dvt":"Tuýp","khoiluong_luy_ke":18.0,"gia_tri_luy_ke_truoc_thue":18450000.0,"den_dot":15,"ngay_cap_nhat":"06/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Phụ gia bê tông chống thấm Sika Latex 25L","dvt":"Lít","khoiluong_luy_ke":50.0,"gia_tri_luy_ke_truoc_thue":3150000.0,"den_dot":15,"ngay_cap_nhat":"06/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Súng bơm keo Hilti","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":2250000.0,"den_dot":15,"ngay_cap_nhat":"06/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"PhuocViet","ten_ncc":"Công ty TNHH Đầu tư phát triển Phước Việt","ten_vat_tu":"Ống đựng keo HIT-CB 500","dvt":"Cái","khoiluong_luy_ke":1.0,"gia_tri_luy_ke_truoc_thue":600000.0,"den_dot":15,"ngay_cap_nhat":"06/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"SongThin","ten_ncc":"Công ty TNHH Thương mại Song Thìn","ten_vat_tu":"Thép cây D10 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":20769.0,"gia_tri_luy_ke_truoc_thue":316727250.0,"den_dot":6,"ngay_cap_nhat":"10/09/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"MT","ma_ncc":"SongThin","ten_ncc":"Công ty TNHH Thương mại Song Thìn","ten_vat_tu":"Thép cây D12 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":35761.0,"gia_tri_luy_ke_truoc_thue":544852450.0,"den_dot":15,"ngay_cap_nhat":"23/11/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"MT","ma_ncc":"SongThin","ten_ncc":"Công ty TNHH Thương mại Song Thìn","ten_vat_tu":"Thép cây D16 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":30354.0,"gia_tri_luy_ke_truoc_thue":456827700.0,"den_dot":6,"ngay_cap_nhat":"10/09/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"MT","ma_ncc":"SongThin","ten_ncc":"Công ty TNHH Thương mại Song Thìn","ten_vat_tu":"Thép cây D20 CB500V (đơn giá theo kg)","dvt":"Kg","khoiluong_luy_ke":38060.0,"gia_tri_luy_ke_truoc_thue":572803000.0,"den_dot":6,"ngay_cap_nhat":"10/09/2026","dvt_nguon":"suy_ra_tu_ten_vat_tu"},{"thau_phu":"MT","ma_ncc":"TamHoaPhat","ten_ncc":"Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát","ten_vat_tu":"Bát chuồn D17","dvt":"cái","khoiluong_luy_ke":400.0,"gia_tri_luy_ke_truoc_thue":8000000.0,"den_dot":23,"ngay_cap_nhat":"19/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"TamHoaPhat","ten_ncc":"Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát","ten_vat_tu":"Chéo giàn giáo kẽm 1,96m dày 1,0mm ốp bo chống gãy trọng lượng 1,7 - 1,8kg dùng cho giáo 1,7m","dvt":"cái","khoiluong_luy_ke":900.0,"gia_tri_luy_ke_truoc_thue":38700000.0,"den_dot":29,"ngay_cap_nhat":"14/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"TamHoaPhat","ten_ncc":"Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát","ten_vat_tu":"Cùm xoay D42&49 giàn giáo","dvt":"cái","khoiluong_luy_ke":100.0,"gia_tri_luy_ke_truoc_thue":2000000.0,"den_dot":23,"ngay_cap_nhat":"19/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"TamHoaPhat","ten_ncc":"Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát","ten_vat_tu":"Giàn giáo kẽm 1,7m có đầu dày 2mm, trọng lượng 12kg","dvt":"khung","khoiluong_luy_ke":900.0,"gia_tri_luy_ke_truoc_thue":264600000.0,"den_dot":29,"ngay_cap_nhat":"14/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"TamHoaPhat","ten_ncc":"Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát","ten_vat_tu":"Khóa cùm tĩnh D49","dvt":"Cái","khoiluong_luy_ke":500.0,"gia_tri_luy_ke_truoc_thue":10000000.0,"den_dot":30,"ngay_cap_nhat":"23/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"TamHoaPhat","ten_ncc":"Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát","ten_vat_tu":"Kích U34 x 500","dvt":"cây","khoiluong_luy_ke":900.0,"gia_tri_luy_ke_truoc_thue":38700000.0,"den_dot":31,"ngay_cap_nhat":"12/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"TamHoaPhat","ten_ncc":"Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát","ten_vat_tu":"Kích chân đế 34 x 500","dvt":"cây","khoiluong_luy_ke":1200.0,"gia_tri_luy_ke_truoc_thue":51600000.0,"den_dot":31,"ngay_cap_nhat":"12/11/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"TamHoaPhat","ten_ncc":"Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát","ten_vat_tu":"Mâm giàn giáo mạ kẽm dùng cho giáo H 1,7m","dvt":"cái","khoiluong_luy_ke":1350.0,"gia_tri_luy_ke_truoc_thue":303750000.0,"den_dot":29,"ngay_cap_nhat":"14/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"TamHoaPhat","ten_ncc":"Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát","ten_vat_tu":"Thang giàn giáo mạ kẽm dùng cho giáo H 1,7m","dvt":"cái","khoiluong_luy_ke":20.0,"gia_tri_luy_ke_truoc_thue":8600000.0,"den_dot":25,"ngay_cap_nhat":"28/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"TamHoaPhat","ten_ncc":"Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát","ten_vat_tu":"Thép hộp kẽm 50x100 dày 1,8mm dài 6m","dvt":"cây","khoiluong_luy_ke":200.0,"gia_tri_luy_ke_truoc_thue":101000000.0,"den_dot":30,"ngay_cap_nhat":"23/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"TamHoaPhat","ten_ncc":"Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát","ten_vat_tu":"Thép hộp kẽm 50x100 dày 2mm dài 6m","dvt":"cây","khoiluong_luy_ke":90.0,"gia_tri_luy_ke_truoc_thue":45900000.0,"den_dot":23,"ngay_cap_nhat":"19/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"TamHoaPhat","ten_ncc":"Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát","ten_vat_tu":"Thép hộp kẽm 50x50 dày 1,4mm dài 6m","dvt":"cây","khoiluong_luy_ke":500.0,"gia_tri_luy_ke_truoc_thue":144000000.0,"den_dot":30,"ngay_cap_nhat":"23/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"TamHoaPhat","ten_ncc":"Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát","ten_vat_tu":"Thép hộp kẽm 50x50 dày 2mm dài 6m","dvt":"cây","khoiluong_luy_ke":300.0,"gia_tri_luy_ke_truoc_thue":100600000.0,"den_dot":23,"ngay_cap_nhat":"19/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"TamHoaPhat","ten_ncc":"Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát","ten_vat_tu":"Thép ống tuýp kẽm D49 dài 6m dày 1,5mm","dvt":"cây","khoiluong_luy_ke":100.0,"gia_tri_luy_ke_truoc_thue":25000000.0,"den_dot":23,"ngay_cap_nhat":"19/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"TamHoaPhat","ten_ncc":"Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát","ten_vat_tu":"Ty ren D17 dài 1m","dvt":"cây","khoiluong_luy_ke":200.0,"gia_tri_luy_ke_truoc_thue":6400000.0,"den_dot":23,"ngay_cap_nhat":"19/08/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"TamHoaPhat","ten_ncc":"Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát","ten_vat_tu":"Ty ren D17 dài 2,5m","dvt":"cây","khoiluong_luy_ke":100.0,"gia_tri_luy_ke_truoc_thue":8000000.0,"den_dot":30,"ngay_cap_nhat":"23/10/2026","dvt_nguon":"danh_muc"},{"thau_phu":"MT","ma_ncc":"TamHoaPhat","ten_ncc":"Công ty TNHH Thiết bị Xây dựng Tâm Hòa Phát","ten_vat_tu":"Ống tuýp kẽm D49 dày 1,8mm dài 6m","dvt":"cây","khoiluong_luy_ke":200.0,"gia_tri_luy_ke_truoc_thue":59000000.0,"den_dot":30,"ngay_cap_nhat":"23/10/2026","dvt_nguon":"danh_muc"}]}},"ghi_chu_dvt":{"danh_muc":"ĐVT lấy đúng từ danh mục vật tư của NCC","danh_muc_gan_giong":"khớp tên gần giống (khác dấu/viết tắt) trong danh mục cùng NCC","danh_muc_ncc_khac":"khớp đúng tên ở danh mục NCC khác","suy_ra_tu_ten_vat_tu":"tên ghi \"đơn giá theo kg\"","null":"chưa xác định, cần bổ sung","hstt":"ĐVT lấy từ các HSTT/HSBN của NCC (giá trị xuất hiện nhiều nhất)","suy_ra_may_moc_cung_ncc":"Máy móc Ngọc Giàu: toàn bộ máy cùng NCC đều là Cái, chưa thấy dòng này trong HSTT","nguoi_dung_xac_nhan":"ĐVT do người dùng xác nhận"},"ghi_chu_tam_hoa_phat":"Tracking đã áp dụng điều chỉnh Đợt 23: TV Khóa cùm tĩnh D49 lũy kế 3.200 và Ống tuýp kẽm D42 dày 1,8mm 61; MT Khóa cùm tĩnh D49 lũy kế 500 (200 + 300). File xuất lấy đúng số này."}$luyke$::jsonb) as ket_qua;

-- ===== supabase/deploy/update-15-nap-tracking.sql =====
-- Cập nhật đợt 15 (2026-11-29): quyền mới của spec 002 (hợp đồng NCC, nạp tracking, khối lượng) và chức năng
-- Quản trị > Nạp tracking (lần cấp hàng, dòng báo nợ, lũy kế đầu kỳ từ thư mục Du lieu luy ke).
-- Chạy sau update-14 trong SQL Editor. Chạy lại nhiều lần vẫn an toàn; không xoá dữ liệu đã nạp.

-- Spec 002 — phần nền: quyền mới (hợp đồng NCC, nạp tracking, khối lượng) và bảng cài đặt chung.
-- Bảng hợp đồng được thêm ở US2. Chạy lại nhiều lần vẫn an toàn.

insert into public.app_permissions (code, feature, label, sort_order) values
  ('contracts.view',  'Hợp đồng NCC',     'Xem hợp đồng, file scan', 32),
  ('contracts.write', 'Hợp đồng NCC',     'Tạo, sửa, huỷ hợp đồng; gắn đơn đặt hàng', 33),
  ('tracking.import', 'Dữ liệu tracking', 'Nạp tracking, ghép mã NCC/vật tư', 34),
  ('volume.view',     'Khối lượng',       'Xem dashboard khối lượng và giá trị báo nợ', 35)
on conflict (code) do update set feature = excluded.feature, label = excluded.label, sort_order = excluded.sort_order;

-- vai trò hệ thống: chỉ thêm quyền còn thiếu, giữ nguyên các quyền đã chỉnh
update public.app_roles r
set permissions = array(select distinct x from unnest(r.permissions || v.add) x order by 1)
from (values ('requester', '{contracts.view,volume.view}'::text[]),
             ('approver',  '{contracts.view,volume.view}'::text[]),
             ('viewer',    '{contracts.view,volume.view}'::text[])) v(code, add)
where r.code = v.code and r.is_system and not (r.permissions @> v.add);

-- ---------- cài đặt chung ----------
create table if not exists public.app_settings (
  key text primary key,
  value jsonb not null,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id) default auth.uid()
);
insert into public.app_settings (key, value) values ('contract_expiring_days', '30')
on conflict (key) do nothing;

alter table public.app_settings enable row level security;
drop policy if exists app_settings_read on public.app_settings;
create policy app_settings_read on public.app_settings for select to authenticated using (true);
drop policy if exists app_settings_write on public.app_settings;
create policy app_settings_write on public.app_settings for update to authenticated
  using (public.has_perm('admin.catalog')) with check (public.has_perm('admin.catalog'));
grant select, update on public.app_settings to authenticated;

-- Spec 002 / US1 — Nạp tracking (Du lieu luy ke) vào app: lần cấp hàng, dòng báo nợ, lũy kế đầu kỳ.
-- Luồng: tracking_import_stage (xem trước, chưa ghi bảng thật) → ghép mã NCC/vật tư → tracking_import_apply.
-- Chạy lại nhiều lần vẫn an toàn.

-- ---------- bảng ----------
create table if not exists public.tracking_imports (
  id bigint generated always as identity primary key,
  status text not null default 'staged' check (status in ('staged', 'applied', 'discarded', 'failed')),
  file_name text not null default '',
  storage_path text,
  versions jsonb not null default '{}',
  summary jsonb not null default '{}',
  created_at timestamptz not null default now(),
  created_by uuid references auth.users(id) default auth.uid(),
  applied_at timestamptz,
  applied_by uuid references auth.users(id)
);
create index if not exists tracking_imports_status on public.tracking_imports (status, created_by);

create table if not exists public.tracking_supplier_map (
  ma_ncc text primary key,
  supplier_id uuid not null references public.suppliers(id) on delete cascade,
  confirmed_by uuid references auth.users(id) default auth.uid(),
  confirmed_at timestamptz not null default now()
);

create table if not exists public.tracking_material_map (
  ma_ncc text not null,
  name_key text not null,
  material_id uuid not null references public.materials(id) on delete cascade,
  confirmed_by uuid references auth.users(id) default auth.uid(),
  confirmed_at timestamptz not null default now(),
  primary key (ma_ncc, name_key)
);

create table if not exists public.tracking_catalog_aliases (
  ma_ncc text not null,
  alias_key text not null,
  standard_name text not null,
  unit text not null default '',
  source_file text not null default '',
  primary key (ma_ncc, alias_key)
);

create table if not exists public.tracking_debit_lines (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  round_no int not null,
  ma_ncc text not null,
  supplier_name text not null default '',
  supplier_id uuid references public.suppliers(id) on delete set null,
  item_name text not null,
  name_key text generated always as (public.vn_fold(item_name)) stored,
  occurrence int not null default 1,
  material_id uuid references public.materials(id) on delete set null,
  unit text not null default '',
  doc_date date,
  qty_period numeric not null default 0,
  qty_cum numeric not null default 0,
  amount_period numeric not null default 0,
  amount_cum numeric not null default 0,
  state text not null default 'active' check (state in ('active', 'removed')),
  first_import_id bigint references public.tracking_imports(id),
  last_import_id bigint references public.tracking_imports(id),
  unique (company_id, round_no, ma_ncc, name_key, occurrence)
);
create index if not exists tracking_debit_lines_supplier on public.tracking_debit_lines (company_id, ma_ncc, round_no);
create index if not exists tracking_debit_lines_material on public.tracking_debit_lines (material_id);

create table if not exists public.tracking_supply_events (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  ma_ncc text not null,
  supplier_name text not null default '',
  supplier_id uuid references public.suppliers(id) on delete set null,
  seq_cum int not null,
  round_no int,
  seq_in_round int,
  request_no text not null default '',
  request_date date,
  note text not null default '',
  needs_check boolean not null default false,
  state text not null default 'active' check (state in ('active', 'removed')),
  first_import_id bigint references public.tracking_imports(id),
  last_import_id bigint references public.tracking_imports(id),
  unique (company_id, ma_ncc, seq_cum)
);
create index if not exists tracking_supply_events_supplier on public.tracking_supply_events (supplier_id);

-- staging: cùng cột với bảng thật + import_id; không có quyền đọc trực tiếp, chỉ qua hàm
create table if not exists public.tracking_stage_debit_lines (
  import_id bigint not null references public.tracking_imports(id) on delete cascade,
  company_id uuid not null,
  round_no int not null,
  ma_ncc text not null,
  supplier_name text not null default '',
  supplier_id uuid,
  item_name text,
  name_key text,
  occurrence int not null default 1,
  material_id uuid,
  unit text not null default '',
  doc_date date,
  qty_period numeric not null default 0,
  qty_cum numeric not null default 0,
  amount_period numeric not null default 0,
  amount_cum numeric not null default 0,
  source_row int
);
create index if not exists tracking_stage_debit_lines_imp on public.tracking_stage_debit_lines (import_id);

create table if not exists public.tracking_stage_supply_events (
  import_id bigint not null references public.tracking_imports(id) on delete cascade,
  company_id uuid not null,
  ma_ncc text not null,
  supplier_name text not null default '',
  supplier_id uuid,
  seq_cum int not null,
  round_no int,
  seq_in_round int,
  request_no text not null default '',
  request_date date,
  note text not null default '',
  needs_check boolean not null default false,
  source_row int
);
create index if not exists tracking_stage_supply_events_imp on public.tracking_stage_supply_events (import_id);

create table if not exists public.tracking_stage_ncc_info (
  import_id bigint not null references public.tracking_imports(id) on delete cascade,
  ma_ncc text not null,
  file text not null default '',
  full_name text,
  address text,
  tax_code text,
  representative text,
  contract_no text,
  contract_signed_date date,
  note text,
  primary key (import_id, ma_ncc)
);

create table if not exists public.tracking_stage_catalog (
  import_id bigint not null references public.tracking_imports(id) on delete cascade,
  ma_ncc text not null,
  alias_key text not null,
  standard_name text not null,
  unit text not null default '',
  source_file text not null default '',
  primary key (import_id, ma_ncc, alias_key)
);

-- ---------- quyền đọc ----------
alter table public.tracking_imports enable row level security;
alter table public.tracking_supplier_map enable row level security;
alter table public.tracking_material_map enable row level security;
alter table public.tracking_catalog_aliases enable row level security;
alter table public.tracking_debit_lines enable row level security;
alter table public.tracking_supply_events enable row level security;
alter table public.tracking_stage_debit_lines enable row level security;
alter table public.tracking_stage_supply_events enable row level security;
alter table public.tracking_stage_ncc_info enable row level security;
alter table public.tracking_stage_catalog enable row level security;

drop policy if exists tracking_imports_read on public.tracking_imports;
create policy tracking_imports_read on public.tracking_imports for select to authenticated
  using (public.has_perm('tracking.import'));
drop policy if exists tracking_supplier_map_read on public.tracking_supplier_map;
create policy tracking_supplier_map_read on public.tracking_supplier_map for select to authenticated
  using (public.has_perm('tracking.import') or public.has_perm('volume.view'));
drop policy if exists tracking_material_map_read on public.tracking_material_map;
create policy tracking_material_map_read on public.tracking_material_map for select to authenticated
  using (public.has_perm('tracking.import') or public.has_perm('volume.view'));
drop policy if exists tracking_catalog_aliases_read on public.tracking_catalog_aliases;
create policy tracking_catalog_aliases_read on public.tracking_catalog_aliases for select to authenticated
  using (public.has_perm('tracking.import') or public.has_perm('volume.view'));
drop policy if exists tracking_debit_lines_read on public.tracking_debit_lines;
create policy tracking_debit_lines_read on public.tracking_debit_lines for select to authenticated
  using (public.has_perm('volume.view') and (company_id = public.auth_company() or public.auth_sees_all()));
drop policy if exists tracking_supply_events_read on public.tracking_supply_events;
create policy tracking_supply_events_read on public.tracking_supply_events for select to authenticated
  using (public.has_perm('volume.view') and (company_id = public.auth_company() or public.auth_sees_all()));
-- ghi chỉ qua các hàm tracking_* bên dưới; bảng staging không có policy nên không đọc trực tiếp được

-- ---------- ghép NCC, vật tư ----------
drop function if exists public._tracking_match_material(uuid, text);

-- gợi ý NCC trong danh mục cho một mã tracking: đã ghép → mã trùng → tên trùng (tên đầy đủ trong ncc_info hoặc tên trong file)
create or replace function public._tracking_suggest_supplier(p_ma text, p_names text[]) returns table (id uuid, how text)
language sql stable security definer set search_path = public as $$
  (select m.supplier_id, 'map' from tracking_supplier_map m where m.ma_ncc = p_ma
   union all
   select s.id, 'code' from suppliers s where lower(btrim(s.code)) = lower(btrim(p_ma))
   union all
   select s.id, 'name' from suppliers s
   where vn_fold(s.name) in (select vn_fold(n) from unnest(p_names) n where coalesce(btrim(n), '') <> ''))
  limit 1
$$;

-- gán NCC, vật tư, ĐVT, cờ cần kiểm tra cho dữ liệu đang xem trước (gọi lại sau mỗi lần ghép tay)
create or replace function public._tracking_resolve(p_import bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  -- NCC: chỉ nhận tự động khi đã ghép hoặc trùng mã; trùng tên chỉ là gợi ý chờ xác nhận
  with m as (
    select x.ma_ncc, (select g.id from _tracking_suggest_supplier(x.ma_ncc, '{}') g where g.how in ('map', 'code')) id
    from (select ma_ncc from tracking_stage_debit_lines where import_id = p_import
          union select ma_ncc from tracking_stage_supply_events where import_id = p_import) x
  ), a as (
    update tracking_stage_debit_lines l set supplier_id = m.id from m
    where l.import_id = p_import and l.ma_ncc = m.ma_ncc and l.supplier_id is distinct from m.id returning 1
  )
  update tracking_stage_supply_events e set supplier_id = m.id from m
  where e.import_id = p_import and e.ma_ncc = m.ma_ncc and e.supplier_id is distinct from m.id;

  -- vật tư: ghép tay → tên trong danh mục app → tên chuẩn theo danh_muc_vat_tu của NCC; ĐVT theo danh_muc trước (R5).
  -- Thứ tự ghép giống _load_material_baselines nhưng tính khoá tên một lần rồi nối bằng phép bằng (nhanh với vài nghìn dòng).
  with cat as (
    select ma_ncc, alias_key, standard_name, unit from tracking_stage_catalog where import_id = p_import
    union all
    select a.ma_ncc, a.alias_key, a.standard_name, a.unit from tracking_catalog_aliases a
    where not exists (select 1 from tracking_stage_catalog s where s.import_id = p_import and s.ma_ncc = a.ma_ncc)
  ),
  k as (
    select distinct on (l.ma_ncc, l.name_key) l.ma_ncc, l.name_key, l.item_name, l.supplier_id
    from tracking_stage_debit_lines l where l.import_id = p_import order by l.ma_ncc, l.name_key, l.source_row
  ),
  kc as (
    select k.*, c.standard_name, c.unit cat_unit from k
    left join lateral (
      select c.standard_name, c.unit from cat c
      where c.ma_ncc = k.ma_ncc and c.alias_key in (k.name_key, vn_fold_base(k.item_name))
      order by c.alias_key = k.name_key desc limit 1
    ) c on true
  ),
  -- tên cần tìm: tên trong file (ưu tiên 0), tên chuẩn danh_muc (ưu tiên 1)
  q as (
    select ma_ncc, name_key, supplier_id, 0 src, vn_fold(item_name) qk, vn_fold_base(item_name) qb from kc
    union all
    select ma_ncc, name_key, supplier_id, 1, vn_fold(standard_name), vn_fold_base(standard_name) from kc where standard_name is not null
  ),
  mk as (
    select m.id, m.name, m.is_active, vn_fold(m.name) mk, vn_fold_base(m.name) mb from materials m
    union all
    select m.id, m.name, m.is_active, vn_fold(a), vn_fold_base(a) from materials m cross join unnest(m.aliases) a
  ),
  cand as (
    select q.ma_ncc, q.name_key, q.supplier_id, q.src, mk.id, mk.name, mk.is_active, mk.mk = q.qk exact
    from q join mk on mk.mk = q.qk
    union all
    select q.ma_ncc, q.name_key, q.supplier_id, q.src, mk.id, mk.name, mk.is_active, false
    from q join mk on mk.mb = q.qb and q.qb <> ''
  ),
  best as (
    select distinct on (c.ma_ncc, c.name_key) c.ma_ncc, c.name_key, c.id
    from cand c
    order by c.ma_ncc, c.name_key, c.src,
             (c.supplier_id is not null and exists (select 1 from supplier_materials sm
                                                     where sm.material_id = c.id and sm.supplier_id = c.supplier_id)) desc,
             c.exact desc, c.is_active desc, c.name
  ),
  r as (
    select kc.ma_ncc, kc.name_key, kc.cat_unit, coalesce(mm.material_id, best.id) material_id
    from kc
    left join tracking_material_map mm on mm.ma_ncc = kc.ma_ncc and mm.name_key = kc.name_key
    left join best on best.ma_ncc = kc.ma_ncc and best.name_key = kc.name_key
  )
  update tracking_stage_debit_lines l
  set material_id = r.material_id,
      unit = coalesce(nullif(r.cat_unit, ''), (select m.unit from materials m where m.id = r.material_id), '')
  from r where l.import_id = p_import and l.ma_ncc = r.ma_ncc and l.name_key = r.name_key;

  -- lần cấp cần kiểm tra: ghi chú yêu cầu đối chiếu, hoặc N trùng/không nối tiếp trong (thầu phụ, NCC)
  update tracking_stage_supply_events e
  set needs_check = vn_fold(e.note) like '%doi chieu%'
                    or g.dup or g.gap
  from (select company_id, ma_ncc,
               count(*) <> count(distinct seq_cum) dup,
               max(seq_cum) <> count(distinct seq_cum) or min(seq_cum) <> 1 gap
        from tracking_stage_supply_events where import_id = p_import group by company_id, ma_ncc) g
  where e.import_id = p_import and e.company_id = g.company_id and e.ma_ncc = g.ma_ncc;
end $$;

-- ---------- xem trước ----------
create or replace function public._tracking_preview(p_import bigint) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare imp tracking_imports; dl jsonb; ev jsonb; us jsonb; um jsonb; ni jsonb; be jsonb;
        ev_scope boolean;
begin
  select * into imp from tracking_imports where id = p_import;
  ev_scope := imp.versions ? 'lan_cap';

  -- dòng báo nợ: so với bảng thật theo khoá, chỉ trong các công ty có file
  with s as (select * from tracking_stage_debit_lines where import_id = p_import),
  cos as (select distinct company_id from s),
  cmp as (
    select case when t.id is null then 'new'
                when t.state = 'removed'
                  or (t.item_name, t.supplier_name, t.doc_date, t.qty_period, t.qty_cum, t.amount_period, t.amount_cum, t.unit,
                      t.supplier_id, t.material_id)
                     is distinct from (s.item_name, s.supplier_name, s.doc_date, s.qty_period, s.qty_cum, s.amount_period,
                                       s.amount_cum, s.unit, s.supplier_id, s.material_id) then 'changed'
                else 'unchanged' end k
    from s left join tracking_debit_lines t
      on t.company_id = s.company_id and t.round_no = s.round_no and t.ma_ncc = s.ma_ncc
     and t.name_key = s.name_key and t.occurrence = s.occurrence
    union all
    select 'removed' from tracking_debit_lines t
    where t.state = 'active' and t.company_id in (select company_id from cos)
      and not exists (select 1 from s where s.company_id = t.company_id and s.round_no = t.round_no and s.ma_ncc = t.ma_ncc
                                        and s.name_key = t.name_key and s.occurrence = t.occurrence)
  )
  select jsonb_build_object('new', count(*) filter (where k = 'new'), 'changed', count(*) filter (where k = 'changed'),
                            'unchanged', count(*) filter (where k = 'unchanged'), 'removed', count(*) filter (where k = 'removed'))
  into dl from cmp;

  -- lần cấp: phạm vi = công ty có file báo nợ hoặc có trong file lần cấp (khi có file lần cấp)
  with s as (select distinct on (company_id, ma_ncc, seq_cum) * from tracking_stage_supply_events where import_id = p_import
             order by company_id, ma_ncc, seq_cum, source_row),
  cos as (select company_id from tracking_stage_debit_lines where import_id = p_import
          union select company_id from tracking_stage_supply_events where import_id = p_import),
  cmp as (
    select case when t.id is null then 'new'
                when t.state = 'removed'
                  or (t.round_no, t.seq_in_round, t.request_no, t.request_date, t.note, t.needs_check, t.supplier_name, t.supplier_id)
                     is distinct from (s.round_no, s.seq_in_round, s.request_no, s.request_date, s.note, s.needs_check,
                                       s.supplier_name, s.supplier_id) then 'changed'
                else 'unchanged' end k
    from s left join tracking_supply_events t on t.company_id = s.company_id and t.ma_ncc = s.ma_ncc and t.seq_cum = s.seq_cum
    union all
    select 'removed' from tracking_supply_events t
    where ev_scope and t.state = 'active' and t.company_id in (select company_id from cos)
      and not exists (select 1 from s where s.company_id = t.company_id and s.ma_ncc = t.ma_ncc and s.seq_cum = t.seq_cum)
  )
  select jsonb_build_object('new', count(*) filter (where k = 'new'), 'changed', count(*) filter (where k = 'changed'),
                            'unchanged', count(*) filter (where k = 'unchanged'), 'removed', count(*) filter (where k = 'removed'))
  into ev from cmp;

  -- mã NCC chưa ghép, kèm gợi ý theo tên
  select coalesce(jsonb_agg(jsonb_build_object('maNcc', x.ma_ncc, 'tenNcc', x.ten,
           'suggestion', (select jsonb_build_object('id', s.id, 'name', s.name)
                          from _tracking_suggest_supplier(x.ma_ncc, array[x.ten, n.full_name]) g join suppliers s on s.id = g.id))
         order by x.ma_ncc), '[]')
  into us
  from (select ma_ncc, max(supplier_name) ten from (
          select ma_ncc, supplier_name, supplier_id from tracking_stage_debit_lines where import_id = p_import
          union all select ma_ncc, supplier_name, supplier_id from tracking_stage_supply_events where import_id = p_import) u
        group by ma_ncc having bool_and(supplier_id is null)) x
  left join tracking_stage_ncc_info n on n.import_id = p_import and n.ma_ncc = x.ma_ncc;

  -- tên vật tư chưa khớp danh mục
  select coalesce(jsonb_agg(jsonb_build_object('maNcc', ma_ncc, 'itemName', item_name, 'count', n, 'suggestion', null)
         order by ma_ncc, item_name), '[]')
  into um
  from (select ma_ncc, min(item_name) item_name, count(*) n from tracking_stage_debit_lines
        where import_id = p_import and material_id is null group by ma_ncc, name_key) x;

  -- ncc_info: các trường đang trống của NCC đã ghép có thể điền
  select coalesce(jsonb_agg(jsonb_build_object('maNcc', n.ma_ncc, 'supplierId', s.id,
           'fillFields', to_jsonb(array_remove(array[
              case when s.id is not null and n.address is not null and btrim(s.address) = '' then 'address' end,
              case when s.id is not null and n.tax_code is not null and coalesce(btrim(s.tax_code), '') = '' then 'tax_code' end,
              case when s.id is not null and n.representative is not null and btrim(s.contact_name) = '' then 'contact_name' end,
              case when s.id is not null and n.contract_no is not null and btrim(s.contract_no) = '' then 'contract_no' end], null)),
           'values', jsonb_build_object('address', n.address, 'tax_code', n.tax_code, 'contact_name', n.representative,
                                        'contract_no', n.contract_no, 'contract_signed_date', n.contract_signed_date,
                                        'full_name', n.full_name),
           'createContract', null, 'note', n.note) order by n.ma_ncc), '[]')
  into ni
  from tracking_stage_ncc_info n
  left join lateral (select g.id from _tracking_suggest_supplier(n.ma_ncc, '{}') g where g.how in ('map', 'code')) g on true
  left join suppliers s on s.id = g.id
  where n.import_id = p_import;

  -- lỗi chặn: trùng khoá lần cấp
  select coalesce(jsonb_agg(jsonb_build_object('code', 'TRACKING_DUPLICATE_EVENT',
           'message', format('%s – %s: lần cấp thứ %s xuất hiện %s lần', c.code, d.ma_ncc, d.seq_cum, d.n))), '[]')
  into be
  from (select company_id, ma_ncc, seq_cum, count(*) n from tracking_stage_supply_events where import_id = p_import
        group by 1, 2, 3 having count(*) > 1) d join companies c on c.id = d.company_id;

  return jsonb_build_object(
    'importId', p_import, 'versions', imp.versions, 'debitLines', dl, 'supplyEvents', ev,
    'unmatchedSuppliers', us, 'unmatchedMaterials', um, 'nccInfo', ni, 'alerts', '[]'::jsonb,
    'warnings', coalesce(imp.summary->'warnings', '[]'), 'blockingErrors', be);
end $$;

-- bản xem trước của chính người gọi, còn hạn 24 giờ
create or replace function public._tracking_own_import(p_import bigint) returns tracking_imports
language plpgsql security definer set search_path = public as $$
declare imp tracking_imports;
begin
  if not has_perm('tracking.import') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  select * into imp from tracking_imports where id = p_import for update;
  if not found or imp.status <> 'staged' or imp.created_by is distinct from auth.uid()
     or imp.created_at < now() - interval '24 hours' then
    raise exception 'TRACKING_STALE' using errcode = 'P0001';
  end if;
  return imp;
end $$;

create or replace function public._tracking_cleanup() returns void
language plpgsql security definer set search_path = public as $$
declare i bigint;
begin
  -- bản xem trước quá 24 giờ, hoặc bản cũ của người đang nạp (mỗi người một bản) → huỷ, xoá staging
  for i in update tracking_imports set status = 'discarded'
           where status = 'staged' and (created_at < now() - interval '24 hours' or created_by = auth.uid())
           returning id loop
    perform _tracking_clear_stage(i);
  end loop;
end $$;

create or replace function public._tracking_clear_stage(p_import bigint) returns void
language sql security definer set search_path = public as $$
  delete from tracking_stage_debit_lines where import_id = p_import;
  delete from tracking_stage_supply_events where import_id = p_import;
  delete from tracking_stage_ncc_info where import_id = p_import;
  delete from tracking_stage_catalog where import_id = p_import;
$$;

-- ---------- RPC ----------
-- p: TrackingPayload (contracts/tracking-import.md §2). Ghi staging, trả TrackingPreview.
create or replace function public.tracking_import_stage(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  if not has_perm('tracking.import') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if p is null or jsonb_typeof(p->'debitLines') <> 'array' or jsonb_array_length(p->'debitLines') = 0 then
    raise exception 'TRACKING_NO_FILES' using errcode = 'P0001';
  end if;
  perform _tracking_cleanup();

  insert into tracking_imports (file_name, storage_path, versions, summary)
  values (coalesce(p->>'fileName', ''), nullif(p->>'storagePath', ''), coalesce(p->'versions', '{}'),
          jsonb_build_object('warnings', coalesce(p->'warnings', '[]')))
  returning id into v_id;

  -- occurrence tính lại theo khoá của CSDL (vn_fold) và thứ tự dòng trong file (R3)
  insert into tracking_stage_debit_lines (import_id, company_id, round_no, ma_ncc, supplier_name, item_name, name_key, occurrence,
                                          doc_date, qty_period, qty_cum, amount_period, amount_cum, source_row)
  select v_id, c.id, x."round", btrim(x."maNcc"), coalesce(btrim(x."tenNcc"), ''),
         btrim(regexp_replace(x."itemName", '\s+', ' ', 'g')), vn_fold(x."itemName"),
         row_number() over (partition by c.id, x."round", btrim(x."maNcc"), vn_fold(x."itemName") order by x."sourceRow", e.ord),
         x."docDate"::date, coalesce(x."qtyPeriod", 0), coalesce(x."qtyCum", 0), coalesce(x."amountPeriod", 0),
         coalesce(x."amountCum", 0), x."sourceRow"
  from jsonb_array_elements(p->'debitLines') with ordinality e(j, ord)
  cross join lateral jsonb_to_record(e.j) as x(company text, "round" int, "maNcc" text, "tenNcc" text,
         "itemName" text, "docDate" text, "qtyPeriod" numeric, "qtyCum" numeric, "amountPeriod" numeric, "amountCum" numeric,
         "sourceRow" int)
  join companies c on c.code = x.company
  where coalesce(btrim(x."maNcc"), '') <> '' and coalesce(btrim(x."itemName"), '') <> '' and x."round" is not null;

  -- ngày lập hồ sơ trống giữ NULL ở dòng báo nợ; khi dựng lũy kế đầu kỳ mới lấy ngày lớn nhất của đợt (R4)

  insert into tracking_stage_supply_events (import_id, company_id, ma_ncc, supplier_name, seq_cum, round_no, seq_in_round,
                                            request_no, request_date, note, source_row)
  select v_id, c.id, btrim(x."maNcc"), coalesce(btrim(x."tenNcc"), ''), x."seqCum", x."round", x."seqInRound",
         coalesce(x."requestNo", ''), x."requestDate"::date, coalesce(x.note, ''), x."sourceRow"
  from jsonb_to_recordset(coalesce(p->'supplyEvents', '[]')) as x(company text, "maNcc" text, "tenNcc" text, "seqCum" int,
         "round" int, "seqInRound" int, "requestNo" text, "requestDate" text, note text, "sourceRow" int)
  join companies c on c.code = x.company
  where coalesce(btrim(x."maNcc"), '') <> '' and x."seqCum" is not null;

  insert into tracking_stage_ncc_info (import_id, ma_ncc, file, full_name, address, tax_code, representative, contract_no,
                                       contract_signed_date, note)
  select distinct on (btrim(x."maNcc")) v_id, btrim(x."maNcc"), coalesce(x.file, ''), x."fullName", x.address, x."taxCode",
         x.representative, x."contractNo", x."contractSignedDate"::date, x.note
  from jsonb_to_recordset(coalesce(p->'nccInfo', '[]')) as x("maNcc" text, file text, "fullName" text, address text,
         "taxCode" text, representative text, "contractNo" text, "contractSignedDate" text, note text)
  where coalesce(btrim(x."maNcc"), '') <> '';

  insert into tracking_stage_catalog (import_id, ma_ncc, alias_key, standard_name, unit, source_file)
  select distinct on (btrim(x."maNcc"), k.key) v_id, btrim(x."maNcc"), k.key, btrim(x."standardName"),
         coalesce(btrim(x.unit), ''), coalesce(x.file, '')
  from jsonb_to_recordset(coalesce(p->'catalog', '[]')) as x("maNcc" text, file text, "standardName" text, unit text, aliases jsonb)
  cross join lateral (
    select vn_fold(x."standardName") key, 0 pri
    union all select vn_fold(a), 1 from jsonb_array_elements_text(coalesce(x.aliases, '[]')) a
  ) k
  where coalesce(btrim(x."maNcc"), '') <> '' and k.key <> ''
  order by btrim(x."maNcc"), k.key, k.pri;

  perform _tracking_resolve(v_id);
  return _tracking_preview(v_id);
end $$;

-- p: [{maNcc, supplierId}] — lưu bảng ghép (nhớ cho các lần sau), trả bản xem trước tính lại
create or replace function public.tracking_map_suppliers(p_import bigint, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform _tracking_own_import(p_import);
  insert into tracking_supplier_map (ma_ncc, supplier_id)
  select btrim(x."maNcc"), x."supplierId" from jsonb_to_recordset(coalesce(p, '[]')) as x("maNcc" text, "supplierId" uuid)
  where coalesce(btrim(x."maNcc"), '') <> '' and x."supplierId" is not null
  on conflict (ma_ncc) do update set supplier_id = excluded.supplier_id, confirmed_by = auth.uid(), confirmed_at = now();
  perform _tracking_resolve(p_import);
  return _tracking_preview(p_import);
end $$;

-- p: [{maNcc, itemName, materialId}]
create or replace function public.tracking_map_materials(p_import bigint, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform _tracking_own_import(p_import);
  insert into tracking_material_map (ma_ncc, name_key, material_id)
  select distinct on (btrim(x."maNcc"), vn_fold(x."itemName")) btrim(x."maNcc"), vn_fold(x."itemName"), x."materialId"
  from jsonb_to_recordset(coalesce(p, '[]')) as x("maNcc" text, "itemName" text, "materialId" uuid)
  where coalesce(btrim(x."maNcc"), '') <> '' and vn_fold(x."itemName") <> '' and x."materialId" is not null
  on conflict (ma_ncc, name_key) do update set material_id = excluded.material_id, confirmed_by = auth.uid(), confirmed_at = now();
  perform _tracking_resolve(p_import);
  return _tracking_preview(p_import);
end $$;

create or replace function public.tracking_import_discard(p_import bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _tracking_own_import(p_import);
  update tracking_imports set status = 'discarded' where id = p_import;
  perform _tracking_clear_stage(p_import);
end $$;

-- Áp dụng bản xem trước vào bảng thật trong một transaction.
-- p: { nccInfo: [{ maNcc, fill: ["address","tax_code","contact_name","contract_no"], createContract }] }
-- Lỗi trong lúc ghi: bảng thật không đổi, lần nạp chuyển "failed", trả { ok: false, error }.
create or replace function public.tracking_import_apply(p_import bigint, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = public as $$
declare imp tracking_imports; pv jsonb; cos uuid[]; ev_cos uuid[]; v_err text; v_detail text; n_base int;
begin
  imp := _tracking_own_import(p_import);
  pv := _tracking_preview(p_import);
  if jsonb_array_length(pv->'blockingErrors') > 0 then
    raise exception 'TRACKING_DUPLICATE_EVENT' using errcode = 'P0001', detail = pv->'blockingErrors'->0->>'message';
  end if;
  select coalesce(array_agg(distinct company_id), '{}') into cos from tracking_stage_debit_lines where import_id = p_import;
  select case when imp.versions ? 'lan_cap'
              then coalesce(array_agg(distinct x), '{}') else '{}' end into ev_cos
  from (select unnest(cos) x union select company_id from tracking_stage_supply_events where import_id = p_import) u;

  begin
    -- 1. dòng báo nợ: thêm mới / cập nhật theo khoá; dòng không còn trong file của công ty có mặt → removed
    insert into tracking_debit_lines as t (company_id, round_no, ma_ncc, supplier_name, supplier_id, item_name, occurrence,
      material_id, unit, doc_date, qty_period, qty_cum, amount_period, amount_cum, state, first_import_id, last_import_id)
    select company_id, round_no, ma_ncc, supplier_name, supplier_id, item_name, occurrence, material_id, unit, doc_date,
           qty_period, qty_cum, amount_period, amount_cum, 'active', p_import, p_import
    from tracking_stage_debit_lines where import_id = p_import
    on conflict (company_id, round_no, ma_ncc, name_key, occurrence) do update
      set supplier_name = excluded.supplier_name, supplier_id = excluded.supplier_id, item_name = excluded.item_name,
          material_id = excluded.material_id, unit = excluded.unit, doc_date = excluded.doc_date,
          qty_period = excluded.qty_period, qty_cum = excluded.qty_cum, amount_period = excluded.amount_period,
          amount_cum = excluded.amount_cum, state = 'active', last_import_id = p_import;
    update tracking_debit_lines t set state = 'removed', last_import_id = p_import
    where t.state = 'active' and t.company_id = any(cos)
      and not exists (select 1 from tracking_stage_debit_lines s where s.import_id = p_import and s.company_id = t.company_id
                        and s.round_no = t.round_no and s.ma_ncc = t.ma_ncc and s.name_key = t.name_key
                        and s.occurrence = t.occurrence);

    -- 2. lần cấp
    insert into tracking_supply_events as t (company_id, ma_ncc, supplier_name, supplier_id, seq_cum, round_no, seq_in_round,
      request_no, request_date, note, needs_check, state, first_import_id, last_import_id)
    select company_id, ma_ncc, supplier_name, supplier_id, seq_cum, round_no, seq_in_round, request_no, request_date, note,
           needs_check, 'active', p_import, p_import
    from tracking_stage_supply_events where import_id = p_import
    on conflict (company_id, ma_ncc, seq_cum) do update
      set supplier_name = excluded.supplier_name, supplier_id = excluded.supplier_id, round_no = excluded.round_no,
          seq_in_round = excluded.seq_in_round, request_no = excluded.request_no, request_date = excluded.request_date,
          note = excluded.note, needs_check = excluded.needs_check, state = 'active', last_import_id = p_import;
    update tracking_supply_events t set state = 'removed', last_import_id = p_import
    where t.state = 'active' and t.company_id = any(ev_cos)
      and not exists (select 1 from tracking_stage_supply_events s where s.import_id = p_import and s.company_id = t.company_id
                        and s.ma_ncc = t.ma_ncc and s.seq_cum = t.seq_cum);

    -- 3. danh mục tên chuẩn của các NCC có file danh_muc trong lần nạp
    delete from tracking_catalog_aliases a
    where a.ma_ncc in (select ma_ncc from tracking_stage_catalog where import_id = p_import);
    insert into tracking_catalog_aliases (ma_ncc, alias_key, standard_name, unit, source_file)
    select ma_ncc, alias_key, standard_name, unit, source_file from tracking_stage_catalog where import_id = p_import;

    -- 4. dựng lại lũy kế đầu kỳ của các công ty có file (R4): mỗi (NCC, vật tư) lấy dòng đợt lớn nhất
    delete from material_baselines where company_id = any(cos);
    insert into material_baselines (company_id, supplier_code, supplier_id, supplier_name, material_id, name, unit, qty, amount,
                                    to_round, as_of, source)
    select distinct on (l.company_id, l.ma_ncc, l.name_key)
           l.company_id, l.ma_ncc, l.supplier_id, l.supplier_name, l.material_id, l.item_name, l.unit, l.qty_cum, l.amount_cum,
           l.round_no,
           coalesce(l.doc_date, (select max(d.doc_date) from tracking_debit_lines d where d.company_id = l.company_id
                                   and d.round_no = l.round_no and d.state = 'active')),
           'tracking #' || p_import
    from tracking_debit_lines l
    where l.state = 'active' and l.company_id = any(cos)
    order by l.company_id, l.ma_ncc, l.name_key, l.round_no desc, l.occurrence desc;
    get diagnostics n_base = row_count;

    -- 5. ncc_info: chỉ điền các trường đang trống mà người dùng đã chọn (FR-001d)
    update suppliers s set
      address = case when 'address' = any(f.fill) and btrim(s.address) = '' and n.address is not null then n.address else s.address end,
      tax_code = case when 'tax_code' = any(f.fill) and coalesce(btrim(s.tax_code), '') = '' and n.tax_code is not null
                      then n.tax_code else s.tax_code end,
      contact_name = case when 'contact_name' = any(f.fill) and btrim(s.contact_name) = '' and n.representative is not null
                          then n.representative else s.contact_name end,
      contract_no = case when 'contract_no' = any(f.fill) and btrim(s.contract_no) = '' and n.contract_no is not null
                         then n.contract_no else s.contract_no end
    from (select btrim(x."maNcc") ma_ncc, array(select jsonb_array_elements_text(coalesce(x.fill, '[]'))) fill
          from jsonb_to_recordset(coalesce(p->'nccInfo', '[]')) as x("maNcc" text, fill jsonb)) f
    join tracking_stage_ncc_info n on n.import_id = p_import and n.ma_ncc = f.ma_ncc
    cross join lateral (select g.id from _tracking_suggest_supplier(f.ma_ncc, '{}') g where g.how in ('map', 'code')) g
    where s.id = g.id and cardinality(f.fill) > 0;

    update tracking_imports
    set status = 'applied', applied_at = now(), applied_by = auth.uid(),
        summary = summary || jsonb_build_object('debitLines', pv->'debitLines', 'supplyEvents', pv->'supplyEvents',
                    'unmatchedSuppliers', jsonb_array_length(pv->'unmatchedSuppliers'),
                    'unmatchedMaterials', jsonb_array_length(pv->'unmatchedMaterials'), 'baselines', n_base,
                    'companies', (select coalesce(jsonb_agg(code order by code), '[]') from companies where id = any(cos)))
    where id = p_import;
    perform _tracking_clear_stage(p_import);
  exception when others then
    get stacked diagnostics v_err = message_text, v_detail = pg_exception_detail;
    update tracking_imports set status = 'failed', summary = summary || jsonb_build_object('error', v_err, 'detail', v_detail)
    where id = p_import;
    perform _tracking_clear_stage(p_import);
    return jsonb_build_object('ok', false, 'error', v_err, 'detail', v_detail);
  end;
  return jsonb_build_object('ok', true, 'summary', (select summary from tracking_imports where id = p_import));
end $$;

revoke execute on function public._tracking_suggest_supplier(text, text[]),
  public._tracking_resolve(bigint), public._tracking_preview(bigint), public._tracking_own_import(bigint),
  public._tracking_cleanup(), public._tracking_clear_stage(bigint) from public, anon, authenticated;
grant execute on function public.tracking_import_stage(jsonb), public.tracking_map_suppliers(bigint, jsonb),
  public.tracking_map_materials(bigint, jsonb), public.tracking_import_discard(bigint),
  public.tracking_import_apply(bigint, jsonb) to authenticated;

-- ---------- Storage: file gốc của từng lần nạp ----------
insert into storage.buckets (id, name, public, file_size_limit)
values ('tracking-imports', 'tracking-imports', false, 52428800)
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit;

drop policy if exists tracking_imports_obj_select on storage.objects;
create policy tracking_imports_obj_select on storage.objects for select to authenticated
  using (bucket_id = 'tracking-imports' and public.has_perm('tracking.import'));
drop policy if exists tracking_imports_obj_insert on storage.objects;
create policy tracking_imports_obj_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'tracking-imports' and public.has_perm('tracking.import')
              and (storage.foldername(name))[1] = auth.uid()::text);

-- ===== supabase/deploy/update-16-hop-dong.sql =====
-- Cập nhật đợt 16 (2026-11-29): Hợp đồng NCC — hợp đồng nguyên tắc/mua bán/phụ lục, danh mục vật tư theo hợp đồng
-- (không lưu đơn giá), file scan, gắn hợp đồng vào đơn đặt hàng; nạp tracking có thể tạo hợp đồng từ ncc_info.
-- Chạy sau update-15 trong SQL Editor. Chạy lại nhiều lần vẫn an toàn.
-- LƯU Ý: nếu chạy lại update-15 thì phải chạy lại update-16, vì update-16 gắn bước tạo hợp đồng vào hàm nạp tracking.

-- Spec 002 / US2 — Hợp đồng NCC: hợp đồng nguyên tắc / mua bán / phụ lục, công ty áp dụng, dòng vật tư (không có đơn giá),
-- file scan, gắn đơn đặt hàng. Ghi chỉ qua hàm RPC. Chạy lại nhiều lần vẫn an toàn.

-- ---------- bảng ----------
create table if not exists public.supplier_contracts (
  id uuid primary key default gen_random_uuid(),
  contract_no text not null check (btrim(contract_no) <> ''),
  no_key text generated always as (public.vn_fold(contract_no)) stored,
  kind text not null default 'framework' check (kind in ('framework', 'sale', 'appendix')),
  parent_id uuid references public.supplier_contracts(id),
  supplier_id uuid not null references public.suppliers(id),
  signed_date date,
  valid_from date,
  valid_to date,
  note text not null default '',
  source text not null default 'manual' check (source in ('manual', 'ncc_info')),
  source_ref text not null default '',
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid() references auth.users(id),
  updated_at timestamptz not null default now(),
  updated_by uuid default auth.uid() references auth.users(id),
  cancelled_at timestamptz,
  cancelled_by uuid references auth.users(id),
  cancel_reason text not null default '',
  check (valid_to is null or valid_from is null or valid_to >= valid_from),
  check ((kind = 'appendix') = (parent_id is not null))
);
create unique index if not exists supplier_contracts_no on public.supplier_contracts (no_key);
create index if not exists supplier_contracts_supplier on public.supplier_contracts (supplier_id);
create index if not exists supplier_contracts_parent on public.supplier_contracts (parent_id);

create table if not exists public.supplier_contract_companies (
  contract_id uuid not null references public.supplier_contracts(id) on delete cascade,
  company_id uuid not null references public.companies(id),
  primary key (contract_id, company_id)
);

create table if not exists public.supplier_contract_lines (
  id uuid primary key default gen_random_uuid(),
  contract_id uuid not null references public.supplier_contracts(id) on delete cascade,
  line_no int not null default 1,
  material_id uuid not null references public.materials(id),
  unit text not null default '',
  qty numeric check (qty is null or qty > 0),
  note text not null default '',
  unique (contract_id, material_id)
);
create index if not exists supplier_contract_lines_material on public.supplier_contract_lines (material_id);

create table if not exists public.supplier_contract_files (
  id uuid primary key default gen_random_uuid(),
  contract_id uuid not null references public.supplier_contracts(id) on delete cascade,
  storage_path text not null unique,
  file_name text not null,
  mime text not null default '',
  size bigint not null default 0,
  uploaded_at timestamptz not null default now(),
  uploaded_by uuid default auth.uid() references auth.users(id),
  deleted_at timestamptz,
  deleted_by uuid references auth.users(id)
);
create index if not exists supplier_contract_files_contract on public.supplier_contract_files (contract_id) where deleted_at is null;

alter table public.purchase_orders add column if not exists contract_id uuid references public.supplier_contracts(id);
create index if not exists purchase_orders_contract on public.purchase_orders (contract_id);

-- ---------- kiểm tra ----------
-- phụ lục: hợp đồng gốc cùng NCC, không phải phụ lục
create or replace function public.check_supplier_contract() returns trigger
language plpgsql set search_path = public as $$
declare par supplier_contracts;
begin
  if new.kind = 'appendix' then
    select * into par from supplier_contracts where id = new.parent_id;
    if not found or par.kind = 'appendix' or par.supplier_id <> new.supplier_id or par.id = new.id then
      raise exception 'CONTRACT_APPENDIX_PARENT' using errcode = 'P0001';
    end if;
  end if;
  new.updated_at := now();
  new.updated_by := coalesce(auth.uid(), new.updated_by);
  return new;
end $$;
drop trigger if exists supplier_contracts_check on public.supplier_contracts;
create trigger supplier_contracts_check before insert or update on public.supplier_contracts
  for each row execute function public.check_supplier_contract();

-- đơn đặt hàng gắn hợp đồng: cùng NCC, hợp đồng không huỷ (chỉ kiểm tra khi đổi hợp đồng hoặc NCC)
create or replace function public.check_po_contract() returns trigger
language plpgsql set search_path = public as $$
declare c supplier_contracts;
begin
  if new.contract_id is null then return new; end if;
  if tg_op = 'UPDATE' and new.contract_id is not distinct from old.contract_id
     and new.supplier_id = old.supplier_id then
    return new;
  end if;
  select * into c from supplier_contracts where id = new.contract_id;
  if not found or c.supplier_id <> new.supplier_id or c.cancelled_at is not null then
    raise exception 'CONTRACT_SUPPLIER_MISMATCH' using errcode = 'P0001';
  end if;
  return new;
end $$;
drop trigger if exists purchase_orders_contract_check on public.purchase_orders;
create trigger purchase_orders_contract_check before insert or update on public.purchase_orders
  for each row execute function public.check_po_contract();

drop trigger if exists supplier_contracts_audit on public.supplier_contracts;
create trigger supplier_contracts_audit after insert or update or delete on public.supplier_contracts
  for each row execute function public.audit_row();
drop trigger if exists supplier_contract_lines_audit on public.supplier_contract_lines;
create trigger supplier_contract_lines_audit after insert or update or delete on public.supplier_contract_lines
  for each row execute function public.audit_row();
drop trigger if exists supplier_contract_files_audit on public.supplier_contract_files;
create trigger supplier_contract_files_audit after insert or update or delete on public.supplier_contract_files
  for each row execute function public.audit_row();

-- ---------- quyền đọc ----------
-- xem: có quyền contracts.view và (xem mọi công ty, hoặc hợp đồng áp dụng cho công ty mình, hoặc chưa gắn công ty nào)
create or replace function public.can_see_contract(p_id uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select has_perm('contracts.view') and (
    auth_sees_all()
    or exists (select 1 from supplier_contract_companies cc where cc.contract_id = p_id and cc.company_id = auth_company())
    or not exists (select 1 from supplier_contract_companies cc where cc.contract_id = p_id))
$$;

alter table public.supplier_contracts enable row level security;
alter table public.supplier_contract_companies enable row level security;
alter table public.supplier_contract_lines enable row level security;
alter table public.supplier_contract_files enable row level security;

drop policy if exists supplier_contracts_read on public.supplier_contracts;
create policy supplier_contracts_read on public.supplier_contracts for select to authenticated
  using (public.can_see_contract(id));
drop policy if exists supplier_contract_companies_read on public.supplier_contract_companies;
create policy supplier_contract_companies_read on public.supplier_contract_companies for select to authenticated
  using (public.can_see_contract(contract_id));
drop policy if exists supplier_contract_lines_read on public.supplier_contract_lines;
create policy supplier_contract_lines_read on public.supplier_contract_lines for select to authenticated
  using (public.can_see_contract(contract_id));
drop policy if exists supplier_contract_files_read on public.supplier_contract_files;
create policy supplier_contract_files_read on public.supplier_contract_files for select to authenticated
  using (deleted_at is null and public.can_see_contract(contract_id));
-- thêm file: quyền contracts.write; xoá: chỉ đánh dấu deleted_at qua hàm delete_contract_file
drop policy if exists supplier_contract_files_insert on public.supplier_contract_files;
create policy supplier_contract_files_insert on public.supplier_contract_files for insert to authenticated
  with check (public.has_perm('contracts.write') and deleted_at is null and public.can_see_contract(contract_id)
              and storage_path like contract_id::text || '/%');
grant select on public.supplier_contracts, public.supplier_contract_companies, public.supplier_contract_lines,
  public.supplier_contract_files to authenticated;
grant insert on public.supplier_contract_files to authenticated;

-- ---------- trạng thái (tính theo ngày, không lưu) ----------
create or replace view public.supplier_contracts_v with (security_invoker = true) as
select c.*,
  case when c.cancelled_at is not null then 'cancelled'
       when c.valid_from is not null and current_date < c.valid_from then 'not_started'
       when c.valid_to is not null and current_date > c.valid_to then 'expired'
       when c.valid_to is not null and c.valid_to - current_date <=
            coalesce((select (s.value #>> '{}')::int from public.app_settings s where s.key = 'contract_expiring_days'), 30)
         then 'expiring'
       else 'active' end as status,
  s.name as supplier_name,
  p.contract_no as parent_no
from public.supplier_contracts c
join public.suppliers s on s.id = c.supplier_id
left join public.supplier_contracts p on p.id = c.parent_id;
grant select on public.supplier_contracts_v to authenticated;

-- Khối lượng hợp đồng hiệu lực của (NCC, công ty, vật tư): tổng qty của hợp đồng gốc + phụ lục còn hiệu lực
-- (active/expiring, không huỷ) áp dụng cho công ty đó. Trả NULL khi không giới hạn (có dòng qty NULL),
-- 'none' (số 0 dòng) → trả -1 để phân biệt "không có trong hợp đồng".
create or replace function public.contract_qty(p_supplier uuid, p_company uuid, p_material uuid) returns numeric
language sql stable security definer set search_path = public as $$
  with l as (
    select cl.qty from supplier_contract_lines cl
    join supplier_contracts_v c on c.id = cl.contract_id
    where c.supplier_id = p_supplier and cl.material_id = p_material and c.status in ('active', 'expiring')
      and (exists (select 1 from supplier_contract_companies cc where cc.contract_id = c.id and cc.company_id = p_company)
           or not exists (select 1 from supplier_contract_companies cc where cc.contract_id = c.id))
  )
  select case when not exists (select 1 from l) then -1
              when exists (select 1 from l where qty is null) then null
              else (select sum(qty) from l) end
$$;

-- ---------- RPC ----------
-- p: {id, contract_no, kind, parent_id, supplier_id, signed_date, valid_from, valid_to, note,
--     company_ids:[uuid], lines:[{material_id, unit, qty, note}]}. Trả id hợp đồng.
create or replace function public.save_contract(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := nullif(p->>'id', '')::uuid;
  v_old supplier_contracts;
  v_no text := btrim(coalesce(p->>'contract_no', ''));
  v_kind text := coalesce(nullif(p->>'kind', ''), 'framework');
  v_parent uuid := nullif(p->>'parent_id', '')::uuid;
  v_supplier uuid := nullif(p->>'supplier_id', '')::uuid;
begin
  if not has_perm('contracts.write') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if v_no = '' or v_supplier is null or v_kind not in ('framework', 'sale', 'appendix') then
    raise exception 'VALIDATION' using errcode = 'P0001';
  end if;
  if v_kind <> 'appendix' then v_parent := null; end if;
  if v_kind = 'appendix' and v_parent is null then raise exception 'CONTRACT_APPENDIX_PARENT' using errcode = 'P0001'; end if;
  if nullif(p->>'valid_from', '') is not null and nullif(p->>'valid_to', '') is not null
     and (p->>'valid_to')::date < (p->>'valid_from')::date then
    raise exception 'VALIDATION' using errcode = 'P0001', detail = 'valid_to';
  end if;
  if exists (select 1 from supplier_contracts where no_key = vn_fold(v_no) and id is distinct from v_id) then
    raise exception 'CONTRACT_DUPLICATE_NO' using errcode = 'P0001';
  end if;

  if v_id is null then
    insert into supplier_contracts (contract_no, kind, parent_id, supplier_id, signed_date, valid_from, valid_to, note)
    values (v_no, v_kind, v_parent, v_supplier, nullif(p->>'signed_date', '')::date, nullif(p->>'valid_from', '')::date,
            nullif(p->>'valid_to', '')::date, coalesce(p->>'note', ''))
    returning id into v_id;
  else
    select * into v_old from supplier_contracts where id = v_id for update;
    if not found or not can_see_contract(v_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
    if v_old.cancelled_at is not null then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
    -- đổi NCC khi đã có đơn đặt hàng hoặc phụ lục gắn vào thì không cho
    if v_old.supplier_id <> v_supplier and (exists (select 1 from purchase_orders where contract_id = v_id)
                                            or exists (select 1 from supplier_contracts where parent_id = v_id)) then
      raise exception 'CONTRACT_SUPPLIER_MISMATCH' using errcode = 'P0001';
    end if;
    update supplier_contracts set contract_no = v_no, kind = v_kind, parent_id = v_parent, supplier_id = v_supplier,
      signed_date = nullif(p->>'signed_date', '')::date, valid_from = nullif(p->>'valid_from', '')::date,
      valid_to = nullif(p->>'valid_to', '')::date, note = coalesce(p->>'note', '')
    where id = v_id;
  end if;

  delete from supplier_contract_companies where contract_id = v_id;
  insert into supplier_contract_companies (contract_id, company_id)
  select distinct v_id, x::uuid from jsonb_array_elements_text(coalesce(p->'company_ids', '[]')) x where x <> '';

  -- dòng vật tư: thay toàn bộ theo danh sách gửi lên, giữ id dòng cũ khi trùng vật tư
  delete from supplier_contract_lines l where l.contract_id = v_id
    and l.material_id not in (select (x->>'material_id')::uuid from jsonb_array_elements(coalesce(p->'lines', '[]')) x
                              where nullif(x->>'material_id', '') is not null);
  insert into supplier_contract_lines as t (contract_id, line_no, material_id, unit, qty, note)
  select v_id, x.ord::int, (x.j->>'material_id')::uuid,
         coalesce(nullif(btrim(x.j->>'unit'), ''), (select m.unit from materials m where m.id = (x.j->>'material_id')::uuid), ''),
         nullif(x.j->>'qty', '')::numeric, coalesce(x.j->>'note', '')
  from jsonb_array_elements(coalesce(p->'lines', '[]')) with ordinality x(j, ord)
  where nullif(x.j->>'material_id', '') is not null
  on conflict (contract_id, material_id) do update
    set line_no = excluded.line_no, unit = excluded.unit, qty = excluded.qty, note = excluded.note;

  return v_id;
end $$;

create or replace function public.cancel_contract(p_id uuid, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not has_perm('contracts.write') or not can_see_contract(p_id) then
    raise exception 'NOT_ALLOWED' using errcode = '42501';
  end if;
  update supplier_contracts set cancelled_at = now(), cancelled_by = auth.uid(), cancel_reason = coalesce(btrim(p_reason), '')
  where id = p_id and cancelled_at is null;
  if not found then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
end $$;

create or replace function public.delete_contract_file(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare f supplier_contract_files;
begin
  select * into f from supplier_contract_files where id = p_id and deleted_at is null;
  if not found or not has_perm('contracts.write') or not can_see_contract(f.contract_id) then
    raise exception 'NOT_ALLOWED' using errcode = '42501';
  end if;
  update supplier_contract_files set deleted_at = now(), deleted_by = auth.uid() where id = p_id;
end $$;

-- gắn / bỏ gắn hợp đồng cho đơn đặt hàng (quyền ghi đơn của công ty đơn)
create or replace function public.link_po_contract(p_po uuid, p_contract uuid) returns void
language plpgsql security definer set search_path = public as $$
declare o purchase_orders;
begin
  select * into o from purchase_orders where id = p_po for update;
  if not found or not can_write_company(o.company_id, 'po') then
    raise exception 'NOT_ALLOWED' using errcode = '42501';
  end if;
  if p_contract is not null and not can_see_contract(p_contract) then
    raise exception 'CONTRACT_SUPPLIER_MISMATCH' using errcode = 'P0001';
  end if;
  update purchase_orders set contract_id = p_contract where id = p_po;
end $$;

revoke execute on function public.contract_qty(uuid, uuid, uuid) from anon;
grant execute on function public.save_contract(jsonb), public.cancel_contract(uuid, text),
  public.delete_contract_file(uuid), public.link_po_contract(uuid, uuid), public.contract_qty(uuid, uuid, uuid),
  public.can_see_contract(uuid) to authenticated;

-- ---------- Storage: file scan hợp đồng ----------
insert into storage.buckets (id, name, public, file_size_limit)
values ('contract-files', 'contract-files', false, 20971520)
on conflict (id) do update set public = false;

drop policy if exists contract_files_obj_select on storage.objects;
create policy contract_files_obj_select on storage.objects for select to authenticated
  using (bucket_id = 'contract-files'
         and exists (select 1 from public.supplier_contracts c where c.id::text = (storage.foldername(name))[1]));
drop policy if exists contract_files_obj_insert on storage.objects;
create policy contract_files_obj_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'contract-files' and public.has_perm('contracts.write')
              and exists (select 1 from public.supplier_contracts c where c.id::text = (storage.foldername(name))[1]));

-- ---------- Nạp tracking: tạo hợp đồng nguyên tắc từ ncc_info (research R9) ----------
-- p: { nccInfo: [{ maNcc, createContract: true }] }. Bỏ qua khi NCC chưa ghép, ncc_info không có số hợp đồng,
-- hoặc đã có hợp đồng cùng số. Công ty áp dụng = các công ty có dữ liệu tracking của NCC trong lần nạp.
create or replace function public._tracking_create_contracts(p_import bigint, p jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare r record; v_id uuid; n int := 0;
begin
  for r in
    select n.*, g.id supplier_id
    from jsonb_to_recordset(coalesce(p->'nccInfo', '[]')) as f("maNcc" text, "createContract" boolean)
    join tracking_stage_ncc_info n on n.import_id = p_import and n.ma_ncc = btrim(f."maNcc")
    cross join lateral (select g.id from _tracking_suggest_supplier(n.ma_ncc, '{}') g where g.how in ('map', 'code')) g
    where coalesce(f."createContract", false) and coalesce(btrim(n.contract_no), '') <> ''
      and not exists (select 1 from supplier_contracts c where c.no_key = vn_fold(n.contract_no))
  loop
    insert into supplier_contracts (contract_no, kind, supplier_id, signed_date, note, source, source_ref)
    values (btrim(r.contract_no), 'framework', r.supplier_id, r.contract_signed_date, coalesce(r.note, ''), 'ncc_info', r.file)
    returning id into v_id;
    insert into supplier_contract_companies (contract_id, company_id)
    select v_id, company_id from tracking_stage_debit_lines where import_id = p_import and ma_ncc = r.ma_ncc
    union select v_id, company_id from tracking_stage_supply_events where import_id = p_import and ma_ncc = r.ma_ncc;
    n := n + 1;
  end loop;
  return n;
end $$;
revoke execute on function public._tracking_create_contracts(bigint, jsonb) from public, anon, authenticated;

-- Gắn vào hàm đang chạy (giữ nguyên phần thân của đợt 15):
--  _tracking_preview: createContract = đề xuất số hợp đồng + ngày ký + đã có hay chưa;
--  tracking_import_apply: tạo hợp đồng ngay trước khi đánh dấu applied, ghi số hợp đồng đã tạo vào summary.
do $$
declare def text; new_def text;
begin
  def := pg_get_functiondef('public._tracking_preview(bigint)'::regprocedure);
  if position('_tracking_contract_hint' in def) = 0 then
    new_def := replace(def, '''createContract'', null',
      '''createContract'', /*_tracking_contract_hint*/ case when s.id is not null and coalesce(btrim(n.contract_no), '''') <> '''' then '
      || 'jsonb_build_object(''contractNo'', n.contract_no, ''signedDate'', n.contract_signed_date, '
      || '''exists'', exists (select 1 from supplier_contracts sc where sc.no_key = vn_fold(n.contract_no))) end');
    if new_def = def then raise exception 'không tìm thấy createContract trong _tracking_preview'; end if;
    execute new_def;
  end if;

  def := pg_get_functiondef('public.tracking_import_apply(bigint, jsonb)'::regprocedure);
  if position('_tracking_create_contracts' in def) = 0 then
    new_def := replace(def, '    update tracking_imports
    set status = ''applied''',
      '    n_contracts := _tracking_create_contracts(p_import, p);
    update tracking_imports
    set status = ''applied''');
    new_def := replace(new_def, '''baselines'', n_base,', '''baselines'', n_base, ''contracts'', n_contracts,');
    new_def := replace(new_def, 'n_base int;', 'n_base int; n_contracts int := 0;');
    if position('n_contracts int' in new_def) = 0 or position('_tracking_create_contracts(p_import, p)' in new_def) = 0
       or position('''contracts'', n_contracts' in new_def) = 0 then
      raise exception 'không gắn được bước tạo hợp đồng vào tracking_import_apply';
    end if;
    execute new_def;
  end if;
end $$;

-- ===== supabase/deploy/update-17-khoi-luong.sql =====
-- Cập nhật đợt 17 (2026-11-29): Dashboard khối lượng — hàm volume_summary (lũy kế đã cấp, giá trị báo nợ, đã đặt,
-- khối lượng hợp đồng, còn lại / vượt) theo NCC × công ty × vật tư, có lọc kỳ.
-- Chạy sau update-16 trong SQL Editor. Chạy lại nhiều lần vẫn an toàn.

-- Spec 002 / US3: dashboard khối lượng — NCC × công ty × vật tư: lũy kế đã cấp (tracking), giá trị báo nợ, đã đặt (ĐĐH),
-- khối lượng hợp đồng, còn lại / vượt. Lũy kế = cộng khối lượng/giá trị các đợt báo nợ còn hiệu lực (đến cuối kỳ nếu có
-- lọc kỳ), khớp tổng tracking; nhiều tên cùng ghép một vật tư thì cộng lại.
-- Chạy lại nhiều lần vẫn an toàn.

create index if not exists tracking_debit_lines_active on public.tracking_debit_lines (company_id, ma_ncc, name_key, round_no)
  where state = 'active';
create index if not exists purchase_order_lines_material on public.purchase_order_lines (material_id);

-- ngày hiệu lực của một dòng báo nợ: ngày chứng từ; trống thì lấy ngày lớn nhất của cùng NCC trong đợt, rồi của cả đợt
create or replace function public.tracking_line_date(p_company uuid, p_ma text, p_round int, p_date date) returns date
language sql stable security definer set search_path = public as $$
  select coalesce(p_date,
    (select max(d.doc_date) from tracking_debit_lines d
     where d.company_id = p_company and d.round_no = p_round and d.ma_ncc = p_ma and d.state = 'active'),
    (select max(d.doc_date) from tracking_debit_lines d
     where d.company_id = p_company and d.round_no = p_round and d.state = 'active'))
$$;

drop view if exists public.volume_summary_v;
drop function if exists public.volume_summary(date, date, uuid, uuid, uuid, uuid);
create or replace function public.volume_summary(
  p_from date default null, p_to date default null, p_supplier uuid default null, p_company uuid default null,
  p_material uuid default null, p_contract uuid default null)
returns table (
  company_id uuid, company_code text, supplier_id uuid, ma_ncc text, supplier_name text,
  material_id uuid, name_key text, item_name text, unit text,
  qty_supplied_cum numeric, amount_cum numeric, last_round int, last_doc_date date, qty_in_period numeric,
  qty_ordered numeric, qty_contract numeric, qty_remaining numeric, flag text)
language plpgsql stable security definer set search_path = public as $$
declare
  v_csup uuid; v_cmats uuid[];
begin
  if not has_perm('volume.view') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if p_contract is not null then
    if not can_see_contract(p_contract) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
    select c.supplier_id into v_csup from supplier_contracts c where c.id = p_contract;
    -- hợp đồng gốc kèm phụ lục của nó
    select array_agg(distinct l.material_id) into v_cmats from supplier_contract_lines l
    join supplier_contracts c on c.id = l.contract_id
    where c.id = p_contract or c.parent_id = p_contract;
  end if;

  return query
  with lines as (
    select l.*, tracking_line_date(l.company_id, l.ma_ncc, l.round_no, l.doc_date) eff
    from tracking_debit_lines l
    where l.state = 'active'
      and (auth_sees_all() or l.company_id = auth_company())
      and (p_company is null or l.company_id = p_company)
      and (p_supplier is null or l.supplier_id = p_supplier)
      and (p_material is null or l.material_id = p_material)
      and (p_contract is null or (l.supplier_id = v_csup and l.material_id = any(coalesce(v_cmats, '{}'))))
  ),
  -- lũy kế mỗi tên vật tư = cộng khối lượng/giá trị các đợt (đến cuối kỳ nếu lọc kỳ); không dùng cột lũy kế trong file
  -- vì có NCC ghi cột này không liên tục (đã thống nhất 29/11/2026)
  last as (
    select x.company_id, x.ma_ncc, x.name_key, x.supplier_id, max(x.supplier_name) supplier_name, x.material_id,
           min(x.item_name) item_name, max(x.unit) unit, sum(x.qty_period) qty_cum, sum(x.amount_period) amount_cum,
           max(x.round_no) round_no, max(x.eff) eff
    from lines x
    where p_to is null or x.eff <= p_to
    group by x.company_id, x.ma_ncc, x.name_key, x.supplier_id, x.material_id
  ),
  per as (
    select x.company_id, x.ma_ncc, x.name_key, sum(x.qty_period) q from lines x
    where (p_from is not null or p_to is not null) and x.eff >= coalesce(p_from, '-infinity'::date)
      and x.eff <= coalesce(p_to, 'infinity'::date)
    group by 1, 2, 3
  ),
  -- gộp các tên cùng ghép một vật tư (và các mã tracking cùng ghép một NCC); chưa ghép thì giữ riêng theo mã/tên
  sup as (
    select a.company_id, min(a.ma_ncc) ma_ncc, a.supplier_id, max(a.supplier_name) supplier_name,
           a.material_id, case when a.material_id is null then a.name_key end name_key,
           min(a.item_name) item_name, max(a.unit) unit,
           sum(a.qty_cum) qty_cum, sum(a.amount_cum) amount_cum, max(a.round_no) last_round, max(a.eff) last_doc_date,
           sum(coalesce(p.q, 0)) q_period
    from last a
    left join per p on p.company_id = a.company_id and p.ma_ncc = a.ma_ncc and p.name_key = a.name_key
    group by a.company_id, a.supplier_id, case when a.supplier_id is null then a.ma_ncc end,
             a.material_id, case when a.material_id is null then a.name_key end
  ),
  ord as (
    select o.company_id, o.supplier_id, ol.material_id, sum(ol.qty_ordered) q, min(ol.name) name, max(ol.unit) unit
    from purchase_order_lines ol
    join purchase_orders o on o.id = ol.po_id
    where o.status <> 'cancelled' and ol.material_id is not null
      and (auth_sees_all() or o.company_id = auth_company())
      and (p_company is null or o.company_id = p_company)
      and (p_supplier is null or o.supplier_id = p_supplier)
      and (p_material is null or ol.material_id = p_material)
      and (p_contract is null or (o.supplier_id = v_csup and ol.material_id = any(coalesce(v_cmats, '{}'))))
      and (p_from is null or o.order_date >= p_from)
      and (p_to is null or o.order_date <= p_to)
    group by 1, 2, 3
  ),
  j as (
    select coalesce(s.company_id, o.company_id) company_id, coalesce(s.supplier_id, o.supplier_id) supplier_id,
           s.ma_ncc, s.supplier_name, coalesce(s.material_id, o.material_id) material_id, s.name_key,
           coalesce(s.item_name, o.name) item_name, coalesce(nullif(s.unit, ''), o.unit, '') unit,
           coalesce(s.qty_cum, 0) qty_cum, coalesce(s.amount_cum, 0) amount_cum, s.last_round, s.last_doc_date,
           case when p_from is null and p_to is null then null else coalesce(s.q_period, 0) end q_period,
           coalesce(o.q, 0) q_ord
    from sup s
    full join ord o on o.company_id = s.company_id and o.supplier_id = s.supplier_id and o.material_id = s.material_id
  ),
  k as (
    select j.*, case when j.supplier_id is null or j.material_id is null then -1
                     else contract_qty(j.supplier_id, j.company_id, j.material_id) end cq
    from j
  )
  select k.company_id, c.code, k.supplier_id, coalesce(k.ma_ncc, s.code), coalesce(s.name, k.supplier_name),
         k.material_id, k.name_key, coalesce(m.name, k.item_name), k.unit,
         k.qty_cum, k.amount_cum, k.last_round, k.last_doc_date, k.q_period, k.q_ord,
         case when k.cq = -1 then null else k.cq end,
         case when k.cq is null or k.cq = -1 then null else k.cq - k.qty_cum end,
         case when k.cq = -1 then 'outside_contract'
              when k.cq is null then 'unlimited'
              when k.qty_cum > k.cq then 'over'
              else 'ok' end
  from k
  join companies c on c.id = k.company_id
  left join suppliers s on s.id = k.supplier_id
  left join materials m on m.id = k.material_id
  order by coalesce(s.name, k.supplier_name), coalesce(m.name, k.item_name), c.code;
end $$;

revoke execute on function public.volume_summary(date, date, uuid, uuid, uuid, uuid) from public, anon;
grant execute on function public.volume_summary(date, date, uuid, uuid, uuid, uuid), public.tracking_line_date(uuid, text, int, date)
  to authenticated;

-- toàn bộ (không lọc kỳ); lọc theo quyền như hàm
create or replace view public.volume_summary_v with (security_invoker = true) as
select * from public.volume_summary();
grant select on public.volume_summary_v to authenticated;

-- ===== supabase/deploy/update-18-thong-bao.sql =====
-- Cập nhật đợt 18 (2026-11-29): Thông báo trong app — tiêu đề/đường dẫn, tắt từng loại, chống trùng; vượt/ngoài hợp đồng
-- khi nạp tracking, hợp đồng sắp hết hạn, đã nạp tracking.
-- Chạy sau update-17 trong SQL Editor. Chạy lại nhiều lần vẫn an toàn.
-- LƯU Ý: nếu chạy lại update-15 thì phải chạy lại update-16 rồi update-18 (gắn bước vào hàm nạp tracking).

-- Spec 002 / US4: thông báo trong app — tiêu đề, nội dung, đường dẫn, chống trùng; người dùng tự tắt từng loại;
-- người nhận theo quyền + phạm vi công ty; hợp đồng sắp hết hạn; vượt/ngoài hợp đồng khi nạp tracking.
-- Chạy lại nhiều lần vẫn an toàn.

-- ---------- bảng ----------
alter table public.notifications add column if not exists title text not null default '';
alter table public.notifications add column if not exists body text not null default '';
alter table public.notifications add column if not exists link text;
alter table public.notifications add column if not exists ref_table text;
alter table public.notifications add column if not exists ref_id text;
alter table public.notifications add column if not exists dedupe_key text;
create unique index if not exists notifications_dedupe on public.notifications (user_id, dedupe_key) where dedupe_key is not null;
create index if not exists notifications_user_recent on public.notifications (user_id, created_at desc);

create table if not exists public.notification_prefs (
  user_id uuid not null references auth.users(id) on delete cascade,
  kind text not null check (kind in ('pending_approval', 'returned', 'over_contract', 'outside_contract',
                                     'contract_expiring', 'tracking_import')),
  enabled boolean not null default true,
  updated_at timestamptz not null default now(),
  primary key (user_id, kind)
);

-- lần gần nhất mỗi người kiểm tra hợp đồng sắp hết hạn (giới hạn 1 lần/giờ)
create table if not exists public.notification_checks (
  user_id uuid primary key references auth.users(id) on delete cascade,
  expiry_checked_at timestamptz not null default now()
);

alter table public.notification_prefs enable row level security;
alter table public.notification_checks enable row level security;
drop policy if exists notification_prefs_own on public.notification_prefs;
create policy notification_prefs_own on public.notification_prefs for select to authenticated using (user_id = auth.uid());
-- notification_checks: chỉ hàm security definer đọc/ghi

-- ---------- quyền của một người bất kỳ (không phải người đang đăng nhập) ----------
create or replace function public.user_has_perm(u uuid, p text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from profiles pr
    where pr.id = u and pr.is_active
      and ('admin' = any(pr.roles)
           or exists (select 1 from app_roles r where r.code = any(pr.roles) and p = any(r.permissions))))
$$;

-- người u xem được công ty c (c null = không giới hạn công ty)
create or replace function public.user_sees_company(u uuid, c uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select c is null
      or user_has_perm(u, 'scope.all_companies')
      or exists (select 1 from profiles p join units un on un.id = p.unit_id
                 where p.id = u and p.is_active and (un.sees_all_companies or un.company_id = c))
$$;

create or replace function public.notification_enabled(u uuid, k text) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select enabled from notification_prefs where user_id = u and kind = k), true)
$$;

-- Người nhận theo loại (data-model §4). p_company: công ty của dòng; p_contract: hợp đồng (sắp hết hạn).
create or replace function public.notification_recipients(p_kind text, p_company uuid default null,
                                                          p_supplier uuid default null, p_contract uuid default null)
returns setof uuid language sql stable security definer set search_path = public as $$
  select p.id from profiles p
  where p.is_active and notification_enabled(p.id, p_kind)
    and case p_kind
      when 'over_contract' then user_has_perm(p.id, 'volume.view') and user_sees_company(p.id, p_company)
      when 'outside_contract' then user_has_perm(p.id, 'volume.view') and user_sees_company(p.id, p_company)
      when 'contract_expiring' then user_has_perm(p.id, 'contracts.view')
        and (not exists (select 1 from supplier_contract_companies cc where cc.contract_id = p_contract)
             or exists (select 1 from supplier_contract_companies cc
                        where cc.contract_id = p_contract and user_sees_company(p.id, cc.company_id)))
      when 'tracking_import' then user_has_perm(p.id, 'tracking.import')
      else false
    end
$$;

-- Ghi thông báo cho danh sách người nhận; trùng dedupe_key thì bỏ qua. Trả số thông báo mới.
create or replace function public._notify(p_users uuid[], p_kind text, p_title text, p_body text, p_link text,
                                          p_ref_table text default null, p_ref_id text default null,
                                          p_dedupe text default null) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  insert into notifications (user_id, kind, title, body, link, ref_table, ref_id, dedupe_key)
  select distinct u, p_kind, coalesce(p_title, ''), coalesce(p_body, ''), p_link, p_ref_table, p_ref_id, p_dedupe
  from unnest(p_users) u
  where u is not null and notification_enabled(u, p_kind)
  on conflict (user_id, dedupe_key) where dedupe_key is not null do nothing;
  get diagnostics n = row_count;
  return n;
end $$;

-- Thông báo về phiếu (chờ duyệt, bị trả lại) do các hàm cũ ghi chỉ có user_id/request_id/kind:
-- tự điền tiêu đề + đường dẫn, và bỏ qua nếu người nhận đã tắt loại này.
create or replace function public.notifications_fill() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_no text;
begin
  if not notification_enabled(new.user_id, new.kind) then return null; end if;
  if new.request_id is not null and coalesce(new.title, '') = '' then
    select request_no into v_no from requests where id = new.request_id;
    new.title := case new.kind
      when 'pending_approval' then 'Chờ duyệt: phiếu ' || coalesce(v_no, '')
      when 'returned' then 'Phiếu ' || coalesce(v_no, '') || ' bị trả lại'
      else coalesce(v_no, '') end;
    new.link := coalesce(new.link, '/phieu/' || new.request_id);
    new.ref_table := coalesce(new.ref_table, 'requests');
    new.ref_id := coalesce(new.ref_id, new.request_id::text);
  end if;
  return new;
end $$;
drop trigger if exists notifications_fill on public.notifications;
create trigger notifications_fill before insert on public.notifications
  for each row execute function public.notifications_fill();

-- Hợp đồng sắp hết hạn: gọi khi tải trang; chỉ cho người đang đăng nhập, tối đa 1 lần/giờ. Trả số thông báo mới.
create or replace function public.ensure_expiry_notifications() returns int
language plpgsql security definer set search_path = public as $$
declare u uuid := auth.uid(); n int := 0; r record;
begin
  if u is null or not user_has_perm(u, 'contracts.view') then return 0; end if;
  if exists (select 1 from notification_checks where user_id = u and expiry_checked_at > now() - interval '1 hour') then
    return 0;
  end if;
  insert into notification_checks (user_id, expiry_checked_at) values (u, now())
  on conflict (user_id) do update set expiry_checked_at = now();
  for r in
    select c.id, c.contract_no, c.valid_to, c.supplier_name from supplier_contracts_v c
    where c.status = 'expiring' and u in (select notification_recipients('contract_expiring', null, c.supplier_id, c.id))
  loop
    n := n + _notify(array[u], 'contract_expiring', 'Hợp đồng ' || r.contract_no || ' sắp hết hạn',
                     r.supplier_name || ' — hết hạn ngày ' || to_char(r.valid_to, 'DD/MM/YYYY'),
                     '/hop-dong/' || r.id, 'supplier_contracts', r.id::text,
                     'expiring:' || r.id || ':' || r.valid_to);
  end loop;
  return n;
end $$;

-- Sau khi nạp tracking: vượt / ngoài hợp đồng cho các NCC trong lần nạp, và báo đã nạp.
create or replace function public._tracking_notify(p_import bigint) returns int
language plpgsql security definer set search_path = public as $$
declare r record; n int := 0; v_by uuid;
begin
  for r in
    with k as (
      select l.company_id, l.supplier_id, l.material_id, sum(l.qty_period) qty, max(l.round_no) last_round
      from tracking_debit_lines l
      where l.state = 'active' and l.material_id is not null and l.supplier_id is not null
        and l.ma_ncc in (select distinct ma_ncc from tracking_stage_debit_lines where import_id = p_import)
      group by 1, 2, 3
    )
    select k.*, contract_qty(k.supplier_id, k.company_id, k.material_id) cq,
           m.name mat_name, m.unit, s.name sup_name, co.code co_code
    from k join materials m on m.id = k.material_id join suppliers s on s.id = k.supplier_id
    join companies co on co.id = k.company_id
  loop
    if r.cq = -1 then
      n := n + _notify(array(select notification_recipients('outside_contract', r.company_id, r.supplier_id)),
        'outside_contract', 'Ngoài hợp đồng: ' || r.mat_name,
        r.sup_name || ' — ' || r.co_code || ': đã cấp ' || trim_scale(r.qty) || ' ' || r.unit || ', chưa có trong hợp đồng',
        '/khoi-luong/' || r.supplier_id || '/' || r.material_id, 'materials', r.material_id::text,
        'outside:' || r.company_id || ':' || r.supplier_id || ':' || r.material_id);
    elsif r.cq is not null and r.qty > r.cq then
      n := n + _notify(array(select notification_recipients('over_contract', r.company_id, r.supplier_id)),
        'over_contract', 'Vượt khối lượng hợp đồng: ' || r.mat_name,
        r.sup_name || ' — ' || r.co_code || ': lũy kế ' || trim_scale(r.qty) || ' / hợp đồng ' || trim_scale(r.cq) || ' ' || r.unit,
        '/khoi-luong/' || r.supplier_id || '/' || r.material_id, 'materials', r.material_id::text,
        'over:' || r.company_id || ':' || r.supplier_id || ':' || r.material_id || ':' || r.last_round);
    end if;
  end loop;

  select coalesce(applied_by, created_by) into v_by from tracking_imports where id = p_import;
  n := n + _notify(array(select notification_recipients('tracking_import')) || v_by, 'tracking_import',
    'Đã nạp tracking lần #' || p_import, coalesce((select file_name from tracking_imports where id = p_import), ''),
    '/quan-tri/nap-tracking', 'tracking_imports', p_import::text, 'import:' || p_import);
  return n;
end $$;

-- ---------- RPC cho giao diện ----------
create or replace function public.mark_notifications_read(p_ids bigint[] default null) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if auth.uid() is null then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  update notifications set read_at = now()
  where user_id = auth.uid() and read_at is null and (p_ids is null or id = any(p_ids));
  get diagnostics n = row_count;
  return n;
end $$;

create or replace function public.set_notification_pref(p_kind text, p_enabled boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  insert into notification_prefs (user_id, kind, enabled) values (auth.uid(), p_kind, coalesce(p_enabled, true))
  on conflict (user_id, kind) do update set enabled = excluded.enabled, updated_at = now();
end $$;

-- Nối vào tracking_import_apply (sau bước tạo hợp đồng của update-16)
do $$
declare def text; new_def text;
begin
  def := pg_get_functiondef('public.tracking_import_apply(bigint, jsonb)'::regprocedure);
  if position('_tracking_notify' in def) = 0 then
    new_def := replace(def, '    update tracking_imports
    set status = ''applied''',
      '    perform _tracking_notify(p_import);
    update tracking_imports
    set status = ''applied''');
    if new_def = def then raise exception 'không gắn được bước thông báo vào tracking_import_apply'; end if;
    execute new_def;
  end if;
end $$;

revoke execute on function public._notify(uuid[], text, text, text, text, text, text, text),
  public._tracking_notify(bigint), public.notification_recipients(text, uuid, uuid, uuid),
  public.user_has_perm(uuid, text), public.user_sees_company(uuid, uuid), public.notification_enabled(uuid, text)
  from public, anon, authenticated;
revoke execute on function public.ensure_expiry_notifications(), public.mark_notifications_read(bigint[]),
  public.set_notification_pref(text, boolean) from public, anon;
grant execute on function public.ensure_expiry_notifications(), public.mark_notifications_read(bigint[]),
  public.set_notification_pref(text, boolean) to authenticated;
grant select on public.notification_prefs to authenticated;

-- ===== supabase/deploy/update-19-tu-host.sql =====
-- Cập nhật đợt 19 (2026-11-29): tự host trên Postgres thường + PostgREST (spec 003) — đăng nhập trong app, lưu file trên NAS.
-- Chỉ dùng cho DB tự host (sau supabase/bootstrap.sql). KHÔNG chạy trên Supabase Cloud. Chạy lại nhiều lần vẫn an toàn.

-- Spec 003 — tự host trên Postgres thường + PostgREST: đăng nhập trong app, lưu file trên đĩa NAS.
-- Cần chạy sau supabase/bootstrap.sql (schema auth/storage). Chạy lại nhiều lần vẫn an toàn.

-- ===== Đăng nhập =====
create table if not exists auth.login_failures (
  id bigserial primary key,
  email text not null,
  at timestamptz not null default now()
);
create index if not exists login_failures_email_at on auth.login_failures (email, at);

-- Trả về tài khoản khi email + mật khẩu đúng; sai thì trả rỗng (không raise để lượt sai được ghi lại).
-- Quá 10 lần sai trong 15 phút: tạm khoá email đó.
create or replace function public.app_login(p_email text, p_password text)
returns table (id uuid, email text, status text)
language plpgsql security definer set search_path = public, extensions, auth as $$
declare
  e text := lower(trim(coalesce(p_email, '')));
  u auth.users;
  active boolean;
begin
  if e = '' or coalesce(p_password, '') = '' then
    return query select null::uuid, null::text, 'INVALID'::text; return;
  end if;
  delete from auth.login_failures f where f.at < now() - interval '1 day';
  if (select count(*) from auth.login_failures f where f.email = e and f.at > now() - interval '15 minutes') >= 10 then
    return query select null::uuid, null::text, 'LOCKED'::text; return;
  end if;
  select * into u from auth.users x where lower(x.email) = e;
  if u.id is null or u.encrypted_password is null
     or u.encrypted_password <> extensions.crypt(p_password, u.encrypted_password) then
    insert into auth.login_failures (email) values (e);
    return query select null::uuid, null::text, 'INVALID'::text; return;
  end if;
  select p.is_active into active from profiles p where p.id = u.id;
  if (u.banned_until is not null and u.banned_until > now()) or not coalesce(active, false) then
    return query select null::uuid, null::text, 'DISABLED'::text; return;
  end if;
  delete from auth.login_failures f where f.email = e;
  update auth.users x set last_sign_in_at = now() where x.id = u.id;
  return query select u.id, u.email::text, 'OK'::text;
end $$;

-- ===== Lưu file =====
-- Ghi siêu dữ liệu file với quyền của người dùng (security invoker) để áp chính sách RLS storage.objects.
create or replace function public.storage_object_put(p_bucket text, p_name text, p_size bigint, p_mime text)
returns uuid
language plpgsql security invoker set search_path = public, storage as $$
declare
  b storage.buckets;
  new_id uuid;
begin
  if auth.uid() is null then raise exception 'NOT_ALLOWED'; end if;
  if p_name is null or p_name = '' or p_name like '/%' or p_name like '%\\%'
     or p_name ~ '(^|/)\.\.?(/|$)' or length(p_name) > 500 then
    raise exception 'INVALID_PATH';
  end if;
  select * into b from storage.buckets where id = p_bucket;
  if b.id is null then raise exception 'BUCKET_NOT_FOUND'; end if;
  if b.file_size_limit is not null and coalesce(p_size, 0) > b.file_size_limit then
    raise exception 'FILE_TOO_LARGE';
  end if;
  if exists (select 1 from storage.objects o where o.bucket_id = p_bucket and o.name = p_name) then
    raise exception 'DUPLICATE';
  end if;
  insert into storage.objects (bucket_id, name, owner, metadata)
  values (p_bucket, p_name, auth.uid(), jsonb_build_object('size', p_size, 'mimetype', p_mime))
  returning storage.objects.id into new_id;
  return new_id;
end $$;

-- Người dùng có được đọc file này không (RLS select trên storage.objects quyết định)
create or replace function public.storage_object_readable(p_bucket text, p_name text)
returns boolean
language sql stable security invoker set search_path = public, storage as $$
  select exists (select 1 from storage.objects o where o.bucket_id = p_bucket and o.name = p_name)
$$;

-- Bỏ siêu dữ liệu khi ghi file lên đĩa thất bại (chỉ chính người vừa tạo, trong 10 phút)
create or replace function public.storage_object_abort(p_bucket text, p_name text)
returns void
language sql security definer set search_path = public, storage as $$
  delete from storage.objects o
  where o.bucket_id = p_bucket and o.name = p_name and o.owner = auth.uid()
    and o.created_at > now() - interval '10 minutes'
$$;

-- ===== Quyền gọi hàm =====
-- Trên Postgres thường, hàm tạo ra mặc định ai cũng gọi được (PUBLIC, kể cả anon). Với các hàm còn quyền
-- mặc định đó: cấp rõ cho authenticated/service_role rồi thu lại từ PUBLIC. Hàm đã cố ý chặn (revoke) giữ nguyên.
do $$
declare f record;
begin
  for f in
    select p.oid::regprocedure as sig
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and (p.proacl is null
           or exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0 and a.privilege_type = 'EXECUTE'))
  loop
    execute format('grant execute on function %s to authenticated, service_role', f.sig);
    execute format('revoke execute on function %s from public', f.sig);
  end loop;
end $$;
revoke execute on all functions in schema public from anon;
revoke execute on function public.app_login(text, text) from authenticated;
grant execute on function public.app_login(text, text) to anon, service_role;
grant usage, select on all sequences in schema public to authenticated, service_role;
grant select, insert, update, delete on all tables in schema public to authenticated, service_role;

-- PostgREST đọc lại cấu trúc sau khi migration chạy
notify pgrst, 'reload schema';

-- ===== supabase/migrations/20261130000026_volume_perf.sql =====
-- Tăng tốc volume_summary (trang Khối lượng): cùng kết quả, tính theo tập thay vì gọi hàm cho từng dòng.
-- - auth_sees_all()/auth_company() tính 1 lần (trước đây chạy lại cho mỗi dòng báo nợ và mỗi dòng đơn hàng)
-- - ngày hiệu lực của dòng thiếu ngày chứng từ (tracking_line_date) lấy từ bảng gom sẵn theo đợt
-- - khối lượng hợp đồng (contract_qty) gom 1 lần cho mọi cặp NCC × vật tư × công ty
-- Chữ ký và cột trả về giữ nguyên, nên view volume_summary_v và code app không đổi.

create or replace function public.volume_summary(
  p_from date default null, p_to date default null, p_supplier uuid default null, p_company uuid default null,
  p_material uuid default null, p_contract uuid default null)
returns table (
  company_id uuid, company_code text, supplier_id uuid, ma_ncc text, supplier_name text,
  material_id uuid, name_key text, item_name text, unit text,
  qty_supplied_cum numeric, amount_cum numeric, last_round int, last_doc_date date, qty_in_period numeric,
  qty_ordered numeric, qty_contract numeric, qty_remaining numeric, flag text)
language plpgsql stable security definer set search_path = public as $$
declare
  v_csup uuid; v_cmats uuid[];
  v_all boolean := auth_sees_all();
  v_comp uuid := auth_company();
begin
  if not has_perm('volume.view') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if p_contract is not null then
    if not can_see_contract(p_contract) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
    select c.supplier_id into v_csup from supplier_contracts c where c.id = p_contract;
    -- hợp đồng gốc kèm phụ lục của nó
    select array_agg(distinct l.material_id) into v_cmats from supplier_contract_lines l
    join supplier_contracts c on c.id = l.contract_id
    where c.id = p_contract or c.parent_id = p_contract;
  end if;

  return query
  with
  -- ngày chứng từ lớn nhất theo đợt (như tracking_line_date): theo NCC trong đợt, rồi theo cả đợt
  rd_ncc as (
    select d.company_id, d.ma_ncc, d.round_no, max(d.doc_date) dd from tracking_debit_lines d
    where d.state = 'active' group by 1, 2, 3
  ),
  rd_all as (
    select d.company_id, d.round_no, max(d.doc_date) dd from tracking_debit_lines d
    where d.state = 'active' group by 1, 2
  ),
  lines as (
    select l.company_id, l.ma_ncc, l.name_key, l.supplier_id, l.supplier_name, l.material_id, l.item_name, l.unit,
           l.qty_period, l.amount_period, l.round_no,
           coalesce(l.doc_date, a.dd, b.dd) eff
    from tracking_debit_lines l
    left join rd_ncc a on a.company_id = l.company_id and a.ma_ncc = l.ma_ncc and a.round_no = l.round_no
    left join rd_all b on b.company_id = l.company_id and b.round_no = l.round_no
    where l.state = 'active'
      and (v_all or l.company_id = v_comp)
      and (p_company is null or l.company_id = p_company)
      and (p_supplier is null or l.supplier_id = p_supplier)
      and (p_material is null or l.material_id = p_material)
      and (p_contract is null or (l.supplier_id = v_csup and l.material_id = any(coalesce(v_cmats, '{}'))))
  ),
  -- lũy kế mỗi tên vật tư = cộng khối lượng/giá trị các đợt (đến cuối kỳ nếu lọc kỳ); không dùng cột lũy kế trong file
  -- vì có NCC ghi cột này không liên tục (đã thống nhất 29/11/2026)
  last as (
    select x.company_id, x.ma_ncc, x.name_key, x.supplier_id, max(x.supplier_name) supplier_name, x.material_id,
           min(x.item_name) item_name, max(x.unit) unit, sum(x.qty_period) qty_cum, sum(x.amount_period) amount_cum,
           max(x.round_no) round_no, max(x.eff) eff
    from lines x
    where p_to is null or x.eff <= p_to
    group by x.company_id, x.ma_ncc, x.name_key, x.supplier_id, x.material_id
  ),
  per as (
    select x.company_id, x.ma_ncc, x.name_key, sum(x.qty_period) q from lines x
    where (p_from is not null or p_to is not null) and x.eff >= coalesce(p_from, '-infinity'::date)
      and x.eff <= coalesce(p_to, 'infinity'::date)
    group by 1, 2, 3
  ),
  -- gộp các tên cùng ghép một vật tư (và các mã tracking cùng ghép một NCC); chưa ghép thì giữ riêng theo mã/tên
  sup as (
    select a.company_id, min(a.ma_ncc) ma_ncc, a.supplier_id, max(a.supplier_name) supplier_name,
           a.material_id, case when a.material_id is null then a.name_key end name_key,
           min(a.item_name) item_name, max(a.unit) unit,
           sum(a.qty_cum) qty_cum, sum(a.amount_cum) amount_cum, max(a.round_no) last_round, max(a.eff) last_doc_date,
           sum(coalesce(p.q, 0)) q_period
    from last a
    left join per p on p.company_id = a.company_id and p.ma_ncc = a.ma_ncc and p.name_key = a.name_key
    group by a.company_id, a.supplier_id, case when a.supplier_id is null then a.ma_ncc end,
             a.material_id, case when a.material_id is null then a.name_key end
  ),
  ord as (
    select o.company_id, o.supplier_id, ol.material_id, sum(ol.qty_ordered) q, min(ol.name) name, max(ol.unit) unit
    from purchase_order_lines ol
    join purchase_orders o on o.id = ol.po_id
    where o.status <> 'cancelled' and ol.material_id is not null
      and (v_all or o.company_id = v_comp)
      and (p_company is null or o.company_id = p_company)
      and (p_supplier is null or o.supplier_id = p_supplier)
      and (p_material is null or ol.material_id = p_material)
      and (p_contract is null or (o.supplier_id = v_csup and ol.material_id = any(coalesce(v_cmats, '{}'))))
      and (p_from is null or o.order_date >= p_from)
      and (p_to is null or o.order_date <= p_to)
    group by 1, 2, 3
  ),
  j as (
    select coalesce(s.company_id, o.company_id) company_id, coalesce(s.supplier_id, o.supplier_id) supplier_id,
           s.ma_ncc, s.supplier_name, coalesce(s.material_id, o.material_id) material_id, s.name_key,
           coalesce(s.item_name, o.name) item_name, coalesce(nullif(s.unit, ''), o.unit, '') unit,
           coalesce(s.qty_cum, 0) qty_cum, coalesce(s.amount_cum, 0) amount_cum, s.last_round, s.last_doc_date,
           case when p_from is null and p_to is null then null else coalesce(s.q_period, 0) end q_period,
           coalesce(o.q, 0) q_ord
    from sup s
    full join ord o on o.company_id = s.company_id and o.supplier_id = s.supplier_id and o.material_id = s.material_id
  ),
  -- như contract_qty(): dòng hợp đồng còn hiệu lực/sắp hết hạn của NCC × vật tư, áp cho công ty
  -- (hợp đồng không ghi công ty nào thì áp cho mọi công ty)
  cl as (
    select c.supplier_id, l.material_id, l.qty, c.id contract_id
    from supplier_contract_lines l
    join supplier_contracts_v c on c.id = l.contract_id
    where c.status in ('active', 'expiring')
  ),
  keys as (
    select distinct j.supplier_id, j.company_id, j.material_id from j
    where j.supplier_id is not null and j.material_id is not null
  ),
  cq as (
    select k.supplier_id, k.company_id, k.material_id,
           case when count(cl.contract_id) = 0 then -1
                when bool_or(cl.contract_id is not null and cl.qty is null) then null
                else sum(cl.qty) end q
    from keys k
    left join cl on cl.supplier_id = k.supplier_id and cl.material_id = k.material_id
      and (exists (select 1 from supplier_contract_companies cc where cc.contract_id = cl.contract_id and cc.company_id = k.company_id)
           or not exists (select 1 from supplier_contract_companies cc where cc.contract_id = cl.contract_id))
    group by 1, 2, 3
  ),
  k as (
    select j.*, case when j.supplier_id is null or j.material_id is null then -1 else q.q end cq
    from j
    left join cq q on q.supplier_id = j.supplier_id and q.company_id = j.company_id and q.material_id = j.material_id
  )
  select k.company_id, c.code, k.supplier_id, coalesce(k.ma_ncc, s.code), coalesce(s.name, k.supplier_name),
         k.material_id, k.name_key, coalesce(m.name, k.item_name), k.unit,
         k.qty_cum, k.amount_cum, k.last_round, k.last_doc_date, k.q_period, k.q_ord,
         case when k.cq = -1 then null else k.cq end,
         case when k.cq is null or k.cq = -1 then null else k.cq - k.qty_cum end,
         case when k.cq = -1 then 'outside_contract'
              when k.cq is null then 'unlimited'
              when k.qty_cum > k.cq then 'over'
              else 'ok' end
  from k
  join companies c on c.id = k.company_id
  left join suppliers s on s.id = k.supplier_id
  left join materials m on m.id = k.material_id
  order by coalesce(s.name, k.supplier_name), coalesce(m.name, k.item_name), c.code;
end $$;

-- ===== supabase/migrations/20261130000027_rls_perf.sql =====
-- Tăng tốc phân quyền dòng (RLS) — không đổi phạm vi dữ liệu mỗi người được xem.
--
-- Vấn đề: các chính sách SELECT gọi hàm security definer (auth_sees_all, auth_company, has_perm,
-- can_view_request, can_see_contract) cho TỪNG DÒNG. Mỗi lần gọi tốn ~0,2–0,5 ms, nên danh sách
-- phiếu / hợp đồng / khối lượng mất hàng trăm ms chỉ để kiểm tra quyền.
-- Cách sửa: bọc các hàm không phụ thuộc dòng trong (select …) để Postgres tính MỘT lần mỗi truy vấn
-- (initPlan); với hợp đồng, tính sẵn danh sách id được xem một lần.
-- Kiểm chứng trên dữ liệu thật (3 tài khoản: quản trị, người lập, người duyệt): kết quả trùng khớp,
-- trang Phiếu 214–600 ms → 2–3 ms ở tầng CSDL.

-- ── Phiếu đề nghị ───────────────────────────────────────────────────────────────────────────────
-- Giống hệt can_view_request(r) nhưng tách phần không phụ thuộc dòng ra để tính một lần.
drop policy if exists requests_select on public.requests;
create policy requests_select on public.requests for select to authenticated
  using ((select public.auth_sees_all())
         or company_id = (select public.auth_company())
         or (status = 'in_review' and public.is_current_approver(id)));

-- lines_write là "for all" nên cũng bị cộng (OR) vào mọi lệnh SELECT → tách thành insert/update/delete.
-- Điều kiện của nó luôn hẹp hơn lines_select nên bỏ khỏi SELECT không đổi kết quả xem.
drop policy if exists lines_write on public.request_lines;
drop policy if exists lines_insert on public.request_lines;
drop policy if exists lines_update on public.request_lines;
drop policy if exists lines_delete on public.request_lines;
create policy lines_insert on public.request_lines for insert to authenticated
  with check (exists (select 1 from public.requests r where r.id = request_id and r.status = 'draft'
                      and public.can_write_company(r.company_id)));
create policy lines_update on public.request_lines for update to authenticated
  using (exists (select 1 from public.requests r where r.id = request_id and r.status = 'draft'
                 and public.can_write_company(r.company_id)))
  with check (exists (select 1 from public.requests r where r.id = request_id and r.status = 'draft'
                      and public.can_write_company(r.company_id)));
create policy lines_delete on public.request_lines for delete to authenticated
  using (exists (select 1 from public.requests r where r.id = request_id and r.status = 'draft'
                 and public.can_write_company(r.company_id)));

-- ── Đơn đặt hàng, giấy vào cổng, định mức ───────────────────────────────────────────────────────
drop policy if exists po_read on public.purchase_orders;
create policy po_read on public.purchase_orders for select to authenticated
  using ((select public.auth_sees_all()) or company_id = (select public.auth_company()));

drop policy if exists gate_passes_read on public.gate_passes;
create policy gate_passes_read on public.gate_passes for select to authenticated
  using ((select public.auth_sees_all()) or company_id = (select public.auth_company()));

drop policy if exists material_baselines_read on public.material_baselines;
create policy material_baselines_read on public.material_baselines for select to authenticated
  using (company_id = (select public.auth_company()) or (select public.auth_sees_all())
         or (select public.has_perm('admin.catalog')));

-- ── Dữ liệu theo dõi (trang Khối lượng) ────────────────────────────────────────────────────────
drop policy if exists tracking_debit_lines_read on public.tracking_debit_lines;
create policy tracking_debit_lines_read on public.tracking_debit_lines for select to authenticated
  using ((select public.has_perm('volume.view'))
         and (company_id = (select public.auth_company()) or (select public.auth_sees_all())));

drop policy if exists tracking_supply_events_read on public.tracking_supply_events;
create policy tracking_supply_events_read on public.tracking_supply_events for select to authenticated
  using ((select public.has_perm('volume.view'))
         and (company_id = (select public.auth_company()) or (select public.auth_sees_all())));

drop policy if exists tracking_catalog_aliases_read on public.tracking_catalog_aliases;
create policy tracking_catalog_aliases_read on public.tracking_catalog_aliases for select to authenticated
  using ((select public.has_perm('tracking.import')) or (select public.has_perm('volume.view')));

drop policy if exists tracking_material_map_read on public.tracking_material_map;
create policy tracking_material_map_read on public.tracking_material_map for select to authenticated
  using ((select public.has_perm('tracking.import')) or (select public.has_perm('volume.view')));

drop policy if exists tracking_supplier_map_read on public.tracking_supplier_map;
create policy tracking_supplier_map_read on public.tracking_supplier_map for select to authenticated
  using ((select public.has_perm('tracking.import')) or (select public.has_perm('volume.view')));

drop policy if exists tracking_imports_read on public.tracking_imports;
create policy tracking_imports_read on public.tracking_imports for select to authenticated
  using ((select public.has_perm('tracking.import')));

-- ── Hợp đồng NCC ───────────────────────────────────────────────────────────────────────────────
-- Danh sách id hợp đồng người hiện tại được xem — cùng điều kiện với can_see_contract(id),
-- tính một lần mỗi truy vấn thay vì một lần mỗi dòng (hợp đồng, dòng vật tư, công ty, file).
create or replace function public.auth_contract_ids() returns uuid[]
language sql stable security definer set search_path = public as $$
  with f as (select has_perm('contracts.view') v, auth_sees_all() a, auth_company() co)
  select coalesce(array_agg(c.id), '{}'::uuid[])
  from f, supplier_contracts c
  where f.v and (
    f.a
    or exists (select 1 from supplier_contract_companies cc where cc.contract_id = c.id and cc.company_id = f.co)
    or not exists (select 1 from supplier_contract_companies cc where cc.contract_id = c.id))
$$;
revoke all on function public.auth_contract_ids() from public;
grant execute on function public.auth_contract_ids() to authenticated;

drop policy if exists supplier_contracts_read on public.supplier_contracts;
create policy supplier_contracts_read on public.supplier_contracts for select to authenticated
  using (id = any ((select public.auth_contract_ids())::uuid[]));

drop policy if exists supplier_contract_lines_read on public.supplier_contract_lines;
create policy supplier_contract_lines_read on public.supplier_contract_lines for select to authenticated
  using (contract_id = any ((select public.auth_contract_ids())::uuid[]));

drop policy if exists supplier_contract_companies_read on public.supplier_contract_companies;
create policy supplier_contract_companies_read on public.supplier_contract_companies for select to authenticated
  using (contract_id = any ((select public.auth_contract_ids())::uuid[]));

drop policy if exists supplier_contract_files_read on public.supplier_contract_files;
create policy supplier_contract_files_read on public.supplier_contract_files for select to authenticated
  using (deleted_at is null and contract_id = any ((select public.auth_contract_ids())::uuid[]));

notify pgrst, 'reload schema';

-- ===== supabase/migrations/20261130000028_bcrypt_cost.sql =====
-- Bảo mật: nâng độ khó băm mật khẩu bcrypt từ cost 6 (mặc định gen_salt('bf')) lên cost 12.
-- - admin_create_user / admin_set_password: mật khẩu mới băm cost 12.
-- - app_login: đăng nhập đúng mà hash cũ còn cost < 12 thì băm lại ngay (tài khoản cũ tự nâng dần).
-- Không đổi phạm vi quyền; chạy lại nhiều lần vẫn an toàn. Quyền gọi hàm giữ nguyên (create or replace).

create or replace function public.admin_create_user(p_email text, p_password text, p_full_name text, p_position text,
                                                    p_unit uuid, p_roles text[])
returns uuid language plpgsql security definer set search_path = public, auth, extensions as $$
declare uid uuid := gen_random_uuid(); e text := lower(trim(p_email));
begin
  if not has_perm('admin.users') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if e !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Email không hợp lệ'; end if;
  if length(coalesce(p_password, '')) < 8 then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Mật khẩu cần ít nhất 8 ký tự'; end if;
  if exists (select 1 from auth.users where lower(email) = e) then raise exception 'DUPLICATE_EMAIL' using errcode = 'P0001'; end if;
  if 'admin' = any(coalesce(p_roles, '{}')) and not is_admin() then
    raise exception 'NOT_ALLOWED' using errcode = '42501', detail = 'Chỉ quản trị mới gán được vai trò Quản trị';
  end if;

  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, email_change, email_change_token_new, recovery_token)
  values ('00000000-0000-0000-0000-000000000000', uid, 'authenticated', 'authenticated', e, crypt(p_password, gen_salt('bf', 12)), now(),
          '{"provider":"email","providers":["email"]}', jsonb_build_object('full_name', p_full_name), now(), now(), '', '', '', '');
  insert into auth.identities (provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
  values (uid::text, uid, jsonb_build_object('sub', uid::text, 'email', e, 'email_verified', true), 'email', now(), now(), now());

  -- trigger on_auth_user_created đã tạo profile; ghi đơn vị, chức vụ, vai trò
  update profiles set full_name = coalesce(p_full_name, ''), position = coalesce(p_position, ''), unit_id = p_unit,
                      roles = coalesce(nullif(p_roles, '{}'), '{viewer}')
  where id = uid;
  return uid;
end $$;

create or replace function public.admin_set_password(p_user uuid, p_password text) returns void
language plpgsql security definer set search_path = public, auth, extensions as $$
begin
  if not has_perm('admin.users') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if not is_admin() and exists (select 1 from profiles where id = p_user and 'admin' = any(roles)) then
    raise exception 'NOT_ALLOWED' using errcode = '42501', detail = 'Chỉ quản trị mới đổi được mật khẩu tài khoản quản trị';
  end if;
  if length(coalesce(p_password, '')) < 8 then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Mật khẩu cần ít nhất 8 ký tự'; end if;
  update auth.users set encrypted_password = crypt(p_password, gen_salt('bf', 12)), updated_at = now() where id = p_user;
  if not found then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Không tìm thấy người dùng'; end if;
end $$;

create or replace function public.app_login(p_email text, p_password text)
returns table (id uuid, email text, status text)
language plpgsql security definer set search_path = public, extensions, auth as $$
declare
  e text := lower(trim(coalesce(p_email, '')));
  u auth.users;
  active boolean;
begin
  if e = '' or coalesce(p_password, '') = '' then
    return query select null::uuid, null::text, 'INVALID'::text; return;
  end if;
  delete from auth.login_failures f where f.at < now() - interval '1 day';
  if (select count(*) from auth.login_failures f where f.email = e and f.at > now() - interval '15 minutes') >= 10 then
    return query select null::uuid, null::text, 'LOCKED'::text; return;
  end if;
  select * into u from auth.users x where lower(x.email) = e;
  if u.id is null or u.encrypted_password is null
     or u.encrypted_password <> extensions.crypt(p_password, u.encrypted_password) then
    insert into auth.login_failures (email) values (e);
    return query select null::uuid, null::text, 'INVALID'::text; return;
  end if;
  select p.is_active into active from profiles p where p.id = u.id;
  if (u.banned_until is not null and u.banned_until > now()) or not coalesce(active, false) then
    return query select null::uuid, null::text, 'DISABLED'::text; return;
  end if;
  delete from auth.login_failures f where f.email = e;
  -- mật khẩu cũ băm cost thấp (bcrypt cost 6): băm lại cost 12 ngay lúc đã biết mật khẩu đúng
  if coalesce(substring(u.encrypted_password from '^\$2[aby]\$(\d+)\$')::int, 0) < 12 then
    update auth.users x set encrypted_password = extensions.crypt(p_password, extensions.gen_salt('bf', 12)) where x.id = u.id;
  end if;
  update auth.users x set last_sign_in_at = now() where x.id = u.id;
  return query select u.id, u.email::text, 'OK'::text;
end $$;

-- ===== supabase/migrations/20261130000029_ban_dieu_hanh.sql =====
-- Ban điều hành (BĐH) là bên thứ 4 nhận báo nợ cùng Tư vấn / Viễn Đông / Miền Trung (vd: Đá mi giao thẳng cho Ban điều hành).
-- Thêm vào danh mục công ty để nạp tracking (file tracking_bao_no_BDH_vN.csv) và thống kê tổng quan khớp tổng.
-- Không tạo đơn vị riêng: người dùng BĐH vẫn thuộc đơn vị "BĐH dự án / Bộ phận vật tư" (không gắn công ty).
-- Chạy lại nhiều lần vẫn an toàn.
insert into public.companies (code, name, number_suffix, number_aliases) values
  ('BDH', 'Ban điều hành', 'BĐH', '{BDH}')
on conflict (code) do nothing;

-- ===== supabase/migrations/20261130000030_request_no_manual_delete.sql =====
-- Số phiếu: người dùng tự nhập (hệ thống chỉ gợi ý); Quản trị được xoá phiếu.

-- save_request: p.request.request_no là tuỳ chọn, dạng "12" hoặc "12A" (số + chữ cái phụ). Bỏ trống → tự cấp (khi lập mới) hoặc giữ nguyên (khi sửa).
create or replace function public.save_request(p_id uuid, p jsonb) returns public.requests
language plpgsql security invoker set search_path = public as $$
declare
  r requests; q jsonb := p->'request';
  v_no text := nullif(btrim(coalesce(q->>'request_no', '')), '');
  v_m text[];
  v_seq int;
  v_var text;
begin
  if v_no is not null then
    v_m := regexp_match(v_no, '^([0-9]{1,6})([A-Za-z]{0,3})$');
    if v_m is null then raise exception 'INVALID_REQUEST_NO' using errcode = 'P0001'; end if;
    v_seq := v_m[1]::int;
    v_var := upper(v_m[2]);
    if v_seq < 1 then raise exception 'INVALID_REQUEST_NO' using errcode = 'P0001'; end if;
  end if;

  if p_id is null then
    insert into requests (form_type, company_id, request_date, round_label, work_item_id, requester_name, requester_position,
                          addressees, delivery_place, receiver_name, debit_company_text, expected_date, note,
                          request_no_seq, request_no_variant)
    values ((q->>'form_type')::form_type, (q->>'company_id')::uuid, (q->>'request_date')::date, coalesce(q->>'round_label', ''),
            nullif(q->>'work_item_id', '')::uuid, coalesce(q->>'requester_name', ''), coalesce(q->>'requester_position', ''),
            coalesce(array(select jsonb_array_elements_text(q->'addressees')), '{}'), coalesce(q->>'delivery_place', ''),
            coalesce(q->>'receiver_name', ''), coalesce(q->>'debit_company_text', ''), nullif(q->>'expected_date', '')::date,
            coalesce(q->>'note', ''), coalesce(v_seq, 0), coalesce(v_var, ''))
    returning * into r;
  else
    update requests set
      request_date = (q->>'request_date')::date, round_label = coalesce(q->>'round_label', ''),
      work_item_id = nullif(q->>'work_item_id', '')::uuid, requester_name = coalesce(q->>'requester_name', ''),
      requester_position = coalesce(q->>'requester_position', ''),
      addressees = coalesce(array(select jsonb_array_elements_text(q->'addressees')), '{}'),
      delivery_place = coalesce(q->>'delivery_place', ''), receiver_name = coalesce(q->>'receiver_name', ''),
      debit_company_text = coalesce(q->>'debit_company_text', ''), expected_date = nullif(q->>'expected_date', '')::date,
      note = coalesce(q->>'note', ''),
      request_no_seq = coalesce(v_seq, request_no_seq),
      request_no_variant = coalesce(v_var, request_no_variant),
      request_no = case when v_seq is null then request_no else format_request_no(company_id, v_seq, v_var) end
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

-- Xoá phiếu (chỉ Quản trị). Phiếu đã có đơn đặt hàng thì không xoá (phải xoá/chuyển đơn trước).
-- Dòng vật tư, bước duyệt, hồ sơ đính kèm xoá theo; nhật ký thay đổi vẫn giữ lại.
create or replace function public.delete_request(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.has_role('admin') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if exists (select 1 from purchase_orders where request_id = p_id) then
    raise exception 'REQUEST_HAS_ORDERS' using errcode = 'P0001';
  end if;
  delete from requests where id = p_id;
  if not found then raise exception 'NOT_FOUND' using errcode = 'P0002'; end if;
end $$;
revoke all on function public.delete_request(uuid) from public, anon;
grant execute on function public.delete_request(uuid) to authenticated;

-- ===== supabase/migrations/20261130000031_vao_so_sau_duyet.sql =====
-- Quy trình mới: phiếu đề nghị KHÔNG có số khi lập. Duyệt xong, nhân viên có quyền "Vào số phiếu"
-- (vật tư BĐH) mới nhập số + ngày chính thức. Ngày lúc lập chỉ là ngày tạm.

insert into public.app_permissions (code, feature, label, sort_order) values
  ('requests.number', 'Phiếu đề nghị', 'Vào số và ngày chính thức cho phiếu đã duyệt xong (nhân viên vật tư BĐH)', 13)
on conflict (code) do update set feature = excluded.feature, label = excluded.label, sort_order = excluded.sort_order;

-- Vai trò sẵn cho người vào số (Quản trị chỉ việc gán cho người dùng; sửa được ở màn Phân quyền)
insert into public.app_roles (code, name, description, permissions, is_system, sort_order) values
  ('vao_so', 'Vào số phiếu', 'Nhân viên vật tư BĐH: xem mọi công ty, vào số và ngày phiếu đã duyệt xong',
   '{requests.view,requests.number,scope.all_companies,po.view,materials.view}', false, 20)
on conflict (code) do nothing;

-- Không tự cấp số khi lập phiếu mới
create or replace function public.assign_request_no() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.request_no_seq is null or new.request_no_seq = 0 then
    new.request_no_seq := null;
    new.request_no := null;
  elsif new.request_no is null or new.request_no = '' then
    new.request_no := format_request_no(new.company_id, new.request_no_seq, new.request_no_variant);
  end if;
  return new;
end $$;
alter table public.requests alter column request_no_seq set default null;
alter table public.requests drop constraint if exists request_no_present;
alter table public.requests add constraint request_no_present
  check ((request_no is null and request_no_seq is null) or (request_no is not null and request_no_seq > 0)) not valid;

-- save_request: không còn nhận số phiếu (giữ nguyên số nếu phiếu đã được vào số)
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

-- Vào số + ngày chính thức: chỉ người có quyền requests.number, chỉ khi phiếu đã duyệt xong (chưa huỷ).
-- Được vào lại để sửa nhầm. Số dạng "12" hoặc "12A"; trùng số trong công ty → lỗi 23505.
create or replace function public.set_request_number(p_id uuid, p_no text, p_date date) returns public.requests
language plpgsql security definer set search_path = public as $$
declare
  r requests;
  v_no text := nullif(btrim(coalesce(p_no, '')), '');
  v_m text[];
  v_seq int;
  v_var text;
begin
  if not has_perm('requests.number') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if v_no is null then raise exception 'INVALID_REQUEST_NO' using errcode = 'P0001'; end if;
  v_m := regexp_match(v_no, '^([0-9]{1,6})([A-Za-z]{0,3})$');
  if v_m is null or v_m[1]::int < 1 then raise exception 'INVALID_REQUEST_NO' using errcode = 'P0001'; end if;
  if p_date is null then raise exception 'VALIDATION' using errcode = 'P0001'; end if;
  v_seq := v_m[1]::int;
  v_var := upper(v_m[2]);

  select * into r from requests where id = p_id;
  if not found then raise exception 'NOT_FOUND' using errcode = 'P0002'; end if;
  if r.status not in ('approved', 'ordered', 'delivered') then raise exception 'NOT_APPROVED' using errcode = 'P0001'; end if;

  update requests set
    request_no_seq = v_seq, request_no_variant = v_var,
    request_no = format_request_no(company_id, v_seq, v_var),
    request_date = p_date, updated_by = auth.uid()
  where id = p_id
  returning * into r;
  return r;
end $$;
revoke all on function public.set_request_number(uuid, text, date) from public, anon;
grant execute on function public.set_request_number(uuid, text, date) to authenticated;

-- Danh sách phiếu đã duyệt xong nhưng chưa có số (cho người vào số)
create or replace function public.requests_awaiting_number() returns setof public.requests
language sql stable security definer set search_path = public as $$
  select r.* from requests r
  where has_perm('requests.number') and r.request_no is null and r.status in ('approved', 'ordered', 'delivered')
  order by r.created_at
$$;
grant execute on function public.requests_awaiting_number() to authenticated;

-- ===== supabase/migrations/20261130000032_van_ban_den_di.sql =====
-- Sổ văn bản đến / đi của Ban điều hành. Mọi người dùng đăng nhập được XEM; chỉ đơn vị
-- "BĐH dự án Long Phú 1 / Bộ phận vật tư" (và Quản trị) được thêm/sửa/xoá.
-- Chạy lại nhiều lần vẫn an toàn.

create or replace function public.can_write_docs() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select 'admin' = any(p.roles) or coalesce(u.name like 'BĐH%', false)
                   from profiles p left join units u on u.id = p.unit_id
                   where p.id = auth.uid() and p.is_active), false)
$$;
create or replace function public.can_read_docs() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid() and is_active)
$$;

create table if not exists public.doc_incoming (
  id uuid primary key default gen_random_uuid(),
  no int not null check (no > 0) unique,
  received_date date not null,
  issuer text not null default '',
  code text not null default '',
  issued_date date,
  content text not null check (btrim(content) <> ''),
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid() references auth.users(id),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id)
);
create table if not exists public.doc_outgoing (
  id uuid primary key default gen_random_uuid(),
  no int not null check (no > 0) unique,
  issued_date date not null,
  code text not null default '',
  content text not null check (btrim(content) <> ''),
  recipients text[] not null default '{}',
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid() references auth.users(id),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id)
);
create index if not exists doc_incoming_date on public.doc_incoming (received_date desc);
create index if not exists doc_outgoing_date on public.doc_outgoing (issued_date desc);

-- file đính kèm: một trong hai khoá ngoại; xoá chỉ đánh dấu deleted_at
create table if not exists public.doc_files (
  id uuid primary key default gen_random_uuid(),
  incoming_id uuid references public.doc_incoming(id) on delete cascade,
  outgoing_id uuid references public.doc_outgoing(id) on delete cascade,
  storage_path text not null unique,
  file_name text not null,
  mime text not null default '',
  size bigint not null default 0,
  uploaded_at timestamptz not null default now(),
  uploaded_by uuid default auth.uid() references auth.users(id),
  deleted_at timestamptz,
  check ((incoming_id is null) <> (outgoing_id is null))
);
create index if not exists doc_files_incoming on public.doc_files (incoming_id) where deleted_at is null;
create index if not exists doc_files_outgoing on public.doc_files (outgoing_id) where deleted_at is null;

-- danh sách gợi ý (đơn vị phát hành / nơi nhận) lưu riêng để không mất khi xoá văn bản
create table if not exists public.doc_options (
  kind text not null check (kind in ('den', 'di')),
  value text not null check (btrim(value) <> ''),
  primary key (kind, value)
);

-- cập nhật updated_at/updated_by
create or replace function public.doc_touch() returns trigger
language plpgsql set search_path = public as $$
begin new.updated_at := now(); new.updated_by := coalesce(auth.uid(), new.updated_by); return new; end $$;
drop trigger if exists doc_incoming_touch on public.doc_incoming;
create trigger doc_incoming_touch before update on public.doc_incoming for each row execute function public.doc_touch();
drop trigger if exists doc_outgoing_touch on public.doc_outgoing;
create trigger doc_outgoing_touch before update on public.doc_outgoing for each row execute function public.doc_touch();
drop trigger if exists doc_incoming_audit on public.doc_incoming;
create trigger doc_incoming_audit after insert or update or delete on public.doc_incoming for each row execute function public.audit_row();
drop trigger if exists doc_outgoing_audit on public.doc_outgoing;
create trigger doc_outgoing_audit after insert or update or delete on public.doc_outgoing for each row execute function public.audit_row();

alter table public.doc_incoming enable row level security;
alter table public.doc_outgoing enable row level security;
alter table public.doc_files enable row level security;
alter table public.doc_options enable row level security;

do $$ declare t text; begin
  foreach t in array array['doc_incoming', 'doc_outgoing', 'doc_options'] loop
    execute format('drop policy if exists %1$s_read on public.%1$s', t);
    execute format('create policy %1$s_read on public.%1$s for select to authenticated using (public.can_read_docs())', t);
    execute format('drop policy if exists %1$s_write on public.%1$s', t);
    execute format('create policy %1$s_write on public.%1$s for all to authenticated using (public.can_write_docs()) with check (public.can_write_docs())', t);
  end loop;
end $$;
drop policy if exists doc_files_read on public.doc_files;
create policy doc_files_read on public.doc_files for select to authenticated using (deleted_at is null and public.can_read_docs());
drop policy if exists doc_files_write on public.doc_files;
create policy doc_files_write on public.doc_files for all to authenticated
  using (public.can_write_docs())
  with check (public.can_write_docs()
              and (storage_path like coalesce(incoming_id, outgoing_id)::text || '/%'));
grant select, insert, update, delete on public.doc_incoming, public.doc_outgoing, public.doc_files, public.doc_options to authenticated;
grant execute on function public.can_write_docs(), public.can_read_docs() to authenticated;

-- kho tệp
insert into storage.buckets (id, name, public, file_size_limit)
values ('doc-files', 'doc-files', false, 20971520)
on conflict (id) do update set public = false;
drop policy if exists doc_files_obj_select on storage.objects;
create policy doc_files_obj_select on storage.objects for select to authenticated
  using (bucket_id = 'doc-files' and public.can_read_docs()
         and ((storage.foldername(name))[1] in (select id::text from public.doc_incoming union all select id::text from public.doc_outgoing)));
drop policy if exists doc_files_obj_insert on storage.objects;
create policy doc_files_obj_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'doc-files' and public.can_write_docs()
              and ((storage.foldername(name))[1] in (select id::text from public.doc_incoming union all select id::text from public.doc_outgoing)));

-- ===== supabase/migrations/20261130000033_quyen_van_ban.sql =====
-- Quyền cho sổ văn bản đến–đi: gán được cho vai trò ở màn Phân quyền.
-- docs.view: xem; docs.write: thêm/sửa/xoá. Người thuộc đơn vị BĐH / Bộ phận vật tư vẫn được ghi (như trước).
-- Chạy lại nhiều lần vẫn an toàn.
insert into public.app_permissions (code, feature, label, sort_order) values
  ('docs.view',  'Văn bản đến – đi', 'Xem sổ văn bản đến, văn bản đi và tệp đính kèm', 36),
  ('docs.write', 'Văn bản đến – đi', 'Thêm, sửa, xoá văn bản đến / đi và tệp đính kèm', 37)
on conflict (code) do update set feature = excluded.feature, label = excluded.label, sort_order = excluded.sort_order;

-- vai trò hệ thống hiện có: ai cũng xem như trước; chỉ thêm quyền còn thiếu, giữ nguyên phần đã chỉnh
update public.app_roles r
set permissions = array(select distinct x from unnest(r.permissions || v.add) x order by 1)
from (values ('requester', '{docs.view}'::text[]),
             ('approver',  '{docs.view}'::text[]),
             ('viewer',    '{docs.view}'::text[]),
             ('vao_so',    '{docs.view,docs.write}'::text[])) v(code, add)
where r.code = v.code and not (r.permissions @> v.add);

create or replace function public.can_write_docs() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select 'admin' = any(p.roles) or coalesce(u.name like 'BĐH%', false)
                   from profiles p left join units u on u.id = p.unit_id
                   where p.id = auth.uid() and p.is_active), false)
         or public.has_perm('docs.write')
$$;
create or replace function public.can_read_docs() returns boolean
language sql stable security definer set search_path = public as $$
  select public.has_perm('docs.view') or public.can_write_docs()
$$;

-- ===== supabase/migrations/20261204000034_kl_hop_dong_cdt.sql =====
-- Khối lượng theo hợp đồng với chủ đầu tư (CĐT), nhập theo từng vật tư ở danh mục Vật tư.
-- Dùng cho cột "KL HĐ với CĐT" và "Tỉ lệ đã cấp / HĐ CĐT" ở trang Khối lượng. Để trống = chưa có số liệu.
alter table public.materials
  add column if not exists qty_owner_contract numeric
  check (qty_owner_contract is null or qty_owner_contract >= 0);
comment on column public.materials.qty_owner_contract is 'Khối lượng theo hợp đồng với chủ đầu tư (cùng đơn vị tính của vật tư), cộng chung cả dự án';

-- ===== supabase/migrations/20261223000035_ho_so_thanh_toan.sql =====
-- Hồ sơ thanh toán: mỗi hồ sơ = nhà cung cấp + đợt thanh toán, gồm hai nhóm file PDF
-- (Hồ sơ thanh toán, Hồ sơ báo nợ). Quyền gán được cho vai trò ở màn Phân quyền.
-- payments.view: xem hồ sơ và file; payments.write: thêm/sửa/xoá hồ sơ và file.
-- Chạy lại nhiều lần vẫn an toàn.
insert into public.app_permissions (code, feature, label, sort_order) values
  ('payments.view',  'Hồ sơ thanh toán', 'Xem hồ sơ thanh toán, hồ sơ báo nợ và file PDF', 38),
  ('payments.write', 'Hồ sơ thanh toán', 'Thêm, sửa, xoá hồ sơ thanh toán và file PDF', 39)
on conflict (code) do update set feature = excluded.feature, label = excluded.label, sort_order = excluded.sort_order;

-- Nhân viên vật tư BĐH (vai trò Vào số) được xem và ghi; các vai trò khác do Quản trị gán thêm.
-- Chỉ thêm quyền còn thiếu, giữ nguyên phần đã chỉnh.
update public.app_roles r
set permissions = array(select distinct x from unnest(r.permissions || v.add) x order by 1)
from (values ('vao_so', '{payments.view,payments.write}'::text[])) v(code, add)
where r.code = v.code and not (r.permissions @> v.add);

create or replace function public.can_write_payments() returns boolean
language sql stable security definer set search_path = public as $$
  select public.has_perm('payments.write')
$$;
create or replace function public.can_read_payments() returns boolean
language sql stable security definer set search_path = public as $$
  select public.has_perm('payments.view') or public.has_perm('payments.write')
$$;

create table if not exists public.payment_dossiers (
  id uuid primary key default gen_random_uuid(),
  supplier_id uuid not null references public.suppliers(id),
  dot text not null check (btrim(dot) <> ''),
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid() references auth.users(id),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id)
);
-- một nhà cung cấp chỉ có một hồ sơ cho mỗi đợt (không phân biệt hoa thường, khoảng trắng đầu/cuối)
create unique index if not exists payment_dossiers_supplier_dot
  on public.payment_dossiers (supplier_id, lower(btrim(dot)));

-- file PDF của hồ sơ; kind: payment = Hồ sơ thanh toán, debt = Hồ sơ báo nợ. Xoá chỉ đánh dấu deleted_at
create table if not exists public.payment_dossier_files (
  id uuid primary key default gen_random_uuid(),
  dossier_id uuid not null references public.payment_dossiers(id) on delete cascade,
  kind text not null check (kind in ('payment', 'debt')),
  storage_path text not null unique,
  file_name text not null,
  mime text not null default 'application/pdf',
  size bigint not null default 0,
  uploaded_at timestamptz not null default now(),
  uploaded_by uuid default auth.uid() references auth.users(id),
  deleted_at timestamptz
);
create index if not exists payment_dossier_files_dossier
  on public.payment_dossier_files (dossier_id, kind) where deleted_at is null;

create or replace function public.payment_touch() returns trigger
language plpgsql set search_path = public as $$
begin new.updated_at := now(); new.updated_by := coalesce(auth.uid(), new.updated_by); return new; end $$;
drop trigger if exists payment_dossiers_touch on public.payment_dossiers;
create trigger payment_dossiers_touch before update on public.payment_dossiers
  for each row execute function public.payment_touch();
drop trigger if exists payment_dossiers_audit on public.payment_dossiers;
create trigger payment_dossiers_audit after insert or update or delete on public.payment_dossiers
  for each row execute function public.audit_row();

drop trigger if exists payment_dossier_files_audit on public.payment_dossier_files;
create trigger payment_dossier_files_audit after insert or update or delete on public.payment_dossier_files
  for each row execute function public.audit_row();

alter table public.payment_dossiers enable row level security;
alter table public.payment_dossier_files enable row level security;

drop policy if exists payment_dossiers_read on public.payment_dossiers;
create policy payment_dossiers_read on public.payment_dossiers for select to authenticated
  using (public.can_read_payments());
drop policy if exists payment_dossiers_write on public.payment_dossiers;
create policy payment_dossiers_write on public.payment_dossiers for all to authenticated
  using (public.can_write_payments()) with check (public.can_write_payments());

drop policy if exists payment_dossier_files_read on public.payment_dossier_files;
create policy payment_dossier_files_read on public.payment_dossier_files for select to authenticated
  using (deleted_at is null and public.can_read_payments());
-- người ghi thấy cả file đã đánh dấu xoá (cần để cập nhật deleted_at); giao diện luôn lọc deleted_at is null
drop policy if exists payment_dossier_files_insert on public.payment_dossier_files;
drop policy if exists payment_dossier_files_update on public.payment_dossier_files;
drop policy if exists payment_dossier_files_write on public.payment_dossier_files;
create policy payment_dossier_files_write on public.payment_dossier_files for all to authenticated
  using (public.can_write_payments())
  with check (public.can_write_payments() and storage_path like dossier_id::text || '/%');

grant select, insert, update, delete on public.payment_dossiers, public.payment_dossier_files to authenticated;
grant execute on function public.can_write_payments(), public.can_read_payments() to authenticated;

-- kho file: riêng tư, tối đa 20 MB mỗi file; đường dẫn {dossier_id}/{ngẫu nhiên}-{tên}.pdf
insert into storage.buckets (id, name, public, file_size_limit)
values ('payment-files', 'payment-files', false, 20971520)
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit;
drop policy if exists payment_files_obj_select on storage.objects;
create policy payment_files_obj_select on storage.objects for select to authenticated
  using (bucket_id = 'payment-files' and public.can_read_payments()
         and (storage.foldername(name))[1] in (select id::text from public.payment_dossiers));
drop policy if exists payment_files_obj_insert on storage.objects;
create policy payment_files_obj_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'payment-files' and public.can_write_payments()
              and (storage.foldername(name))[1] in (select id::text from public.payment_dossiers));

-- ===== supabase/migrations/20261224000036_them_phieu_nhanh.sql =====
-- Thêm phiếu nhanh (như artifact): phiếu đã duyệt/đã giao ghi nhận ngay, không qua luồng duyệt.
-- Người có quyền ghi phiếu của công ty đó (requests.write + can_write_company) dùng được. Chạy lại nhiều lần vẫn an toàn.
create or replace function public.quick_add_request(
  p_company uuid, p_request_no text, p_seq int, p_variant text, p_date date,
  p_work_item uuid, p_materials text, p_expected date, p_delivered date
) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  rid uuid;
begin
  if auth.uid() is null or not public.has_perm('requests.write') or not coalesce(public.can_write_company(p_company), false) then
    raise exception 'NOT_ALLOWED' using errcode = '42501';
  end if;
  insert into public.requests (form_type, company_id, request_no, request_no_seq, request_no_variant, request_date,
    work_item_id, expected_date, delivered_date, note, status, legacy_id)
  values ('other', p_company, p_request_no, p_seq, coalesce(p_variant, ''), p_date, p_work_item, p_expected, p_delivered,
    'Thêm nhanh', case when p_delivered is not null then 'delivered' else 'approved' end::public.request_status,
    'quick:' || gen_random_uuid()::text)
  returning id into rid;
  insert into public.request_lines (request_id, line_no, name, free_text)
  values (rid, 1, coalesce(nullif(btrim(p_materials), ''), '(không ghi vật tư)'), true);
  return rid;
end $$;
revoke all on function public.quick_add_request(uuid, text, int, text, date, uuid, text, date, date) from public, anon;
grant execute on function public.quick_add_request(uuid, text, int, text, date, uuid, text, date, date) to authenticated;
