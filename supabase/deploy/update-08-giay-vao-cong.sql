-- Cập nhật đợt 8 (2026-11-28): Thủ tục > Giấy vào cổng. Dán vào Supabase SQL Editor và bấm Run. Chạy lại nhiều lần vẫn an toàn.

-- Thủ tục > Giấy vào cổng: đăng ký người và phương tiện vào công trường.
-- Mỗi giấy thuộc một công ty, có danh sách người và xe. Luồng: Nháp → Chờ duyệt → Đã duyệt / Bị trả lại; huỷ được ở mọi bước.
-- Ghi chỉ qua hàm RPC để lưu đầu giấy và danh sách trong một transaction.

do $$ begin
  create type public.gate_pass_status as enum ('draft', 'submitted', 'approved', 'rejected', 'cancelled');
exception when duplicate_object then null; end $$;

create table if not exists public.gate_passes (
  id uuid primary key default gen_random_uuid(),
  pass_no text not null unique,
  pass_seq int,
  company_id uuid not null references public.companies(id),
  -- mục đích: delivery = giao vật tư, work = thi công, equipment = đưa máy thiết bị vào, visit = làm việc/khác
  purpose text not null default 'delivery' check (purpose in ('delivery', 'work', 'equipment', 'visit')),
  supplier_id uuid references public.suppliers(id),
  content text not null default '',
  work_area text not null default '',
  gate text not null default '',
  valid_from date not null default current_date,
  valid_to date not null default current_date,
  contact_name text not null default '',
  contact_phone text not null default '',
  note text not null default '',
  status public.gate_pass_status not null default 'draft',
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid() references public.profiles(id),
  submitted_at timestamptz,
  decided_at timestamptz,
  decided_by uuid references public.profiles(id),
  decision_note text not null default '',
  constraint gate_pass_dates check (valid_to >= valid_from)
);
create index if not exists gate_passes_company on public.gate_passes (company_id);
create index if not exists gate_passes_valid on public.gate_passes (valid_from, valid_to);

create table if not exists public.gate_pass_people (
  id uuid primary key default gen_random_uuid(),
  pass_id uuid not null references public.gate_passes(id) on delete cascade,
  line_no int not null,
  full_name text not null,
  id_number text not null default '', -- số CCCD/CMND
  birth_year int check (birth_year is null or birth_year between 1900 and 2100),
  phone text not null default '',
  job text not null default '', -- chức danh / nghề
  note text not null default '',
  unique (pass_id, line_no)
);

create table if not exists public.gate_pass_vehicles (
  id uuid primary key default gen_random_uuid(),
  pass_id uuid not null references public.gate_passes(id) on delete cascade,
  line_no int not null,
  plate_no text not null, -- biển số
  vehicle_type text not null default '', -- loại xe / tải trọng
  driver_name text not null default '',
  cargo text not null default '', -- hàng hoá chở theo
  note text not null default '',
  unique (pass_id, line_no)
);

drop trigger if exists gate_passes_audit on public.gate_passes;
create trigger gate_passes_audit after insert or update or delete on public.gate_passes
  for each row execute function public.audit_row();

-- Đọc: người xem mọi công ty, hoặc giấy thuộc công ty mình. Ghi: chỉ qua hàm RPC bên dưới.
alter table public.gate_passes enable row level security;
alter table public.gate_pass_people enable row level security;
alter table public.gate_pass_vehicles enable row level security;
drop policy if exists gate_passes_read on public.gate_passes;
create policy gate_passes_read on public.gate_passes for select to authenticated
  using (public.auth_sees_all() or company_id = public.auth_company() or public.has_role('approver'));
drop policy if exists gate_pass_people_read on public.gate_pass_people;
create policy gate_pass_people_read on public.gate_pass_people for select to authenticated
  using (exists (select 1 from public.gate_passes g where g.id = pass_id));
drop policy if exists gate_pass_vehicles_read on public.gate_pass_vehicles;
create policy gate_pass_vehicles_read on public.gate_pass_vehicles for select to authenticated
  using (exists (select 1 from public.gate_passes g where g.id = pass_id));

-- Lưu giấy (thêm mới khi p->>'id' rỗng). p: {id, pass_no, company_id, purpose, supplier_id, content, work_area, gate,
-- valid_from, valid_to, contact_name, contact_phone, note,
-- people:[{full_name, id_number, birth_year, phone, job, note}], vehicles:[{plate_no, vehicle_type, driver_name, cargo, note}]}
-- Sửa giấy Bị trả lại thì giấy quay về Nháp.
create or replace function public.save_gate_pass(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := nullif(p->>'id', '')::uuid;
  v_company uuid := nullif(p->>'company_id', '')::uuid;
  v_old gate_passes;
  v_no text := nullif(btrim(p->>'pass_no'), '');
  v_seq int;
  v_from date := coalesce(nullif(p->>'valid_from', '')::date, current_date);
  v_to date := coalesce(nullif(p->>'valid_to', '')::date, nullif(p->>'valid_from', '')::date, current_date);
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
  if jsonb_array_length(coalesce(p->'people', '[]')) + jsonb_array_length(coalesce(p->'vehicles', '[]')) = 0 then
    raise exception 'GP_EMPTY' using errcode = 'P0001';
  end if;

  -- số giấy tự tăng GVC-0001 khi để trống
  perform pg_advisory_xact_lock(hashtext('gate_passes_no'));
  if v_no is null then
    if v_old.id is not null then v_no := v_old.pass_no; v_seq := v_old.pass_seq;
    else
      select coalesce(max(pass_seq), 0) + 1 into v_seq from gate_passes;
      v_no := 'GVC-' || lpad(v_seq::text, 4, '0');
    end if;
  else
    v_seq := nullif(substring(v_no from '^GVC-(\d+)$'), '')::int;
  end if;
  if exists (select 1 from gate_passes where pass_no = v_no and id is distinct from v_id) then
    raise exception 'GP_DUPLICATE_NO' using errcode = 'P0001';
  end if;

  if v_id is null then
    insert into gate_passes (pass_no, pass_seq, company_id) values (v_no, v_seq, v_company) returning id into v_id;
  end if;
  update gate_passes set
    pass_no = v_no, pass_seq = v_seq, company_id = v_company,
    purpose = coalesce(nullif(p->>'purpose', ''), 'delivery'),
    supplier_id = nullif(p->>'supplier_id', '')::uuid,
    content = coalesce(btrim(p->>'content'), ''),
    work_area = coalesce(btrim(p->>'work_area'), ''),
    gate = coalesce(btrim(p->>'gate'), ''),
    valid_from = v_from, valid_to = v_to,
    contact_name = coalesce(btrim(p->>'contact_name'), ''),
    contact_phone = coalesce(btrim(p->>'contact_phone'), ''),
    note = coalesce(btrim(p->>'note'), ''),
    status = 'draft', decided_at = null, decided_by = null
  where id = v_id;

  -- danh sách người và xe được ghi lại toàn bộ mỗi lần lưu
  delete from gate_pass_people where pass_id = v_id;
  delete from gate_pass_vehicles where pass_id = v_id;
  i := 0;
  for l in select * from jsonb_array_elements(coalesce(p->'people', '[]')) loop
    if nullif(btrim(l->>'full_name'), '') is null then raise exception 'VALIDATION' using errcode = 'P0001'; end if;
    i := i + 1;
    insert into gate_pass_people (pass_id, line_no, full_name, id_number, birth_year, phone, job, note)
    values (v_id, i, btrim(l->>'full_name'), coalesce(btrim(l->>'id_number'), ''),
            nullif(l->>'birth_year', '')::int, coalesce(btrim(l->>'phone'), ''),
            coalesce(btrim(l->>'job'), ''), coalesce(btrim(l->>'note'), ''));
  end loop;
  i := 0;
  for l in select * from jsonb_array_elements(coalesce(p->'vehicles', '[]')) loop
    if nullif(btrim(l->>'plate_no'), '') is null then raise exception 'VALIDATION' using errcode = 'P0001'; end if;
    i := i + 1;
    insert into gate_pass_vehicles (pass_id, line_no, plate_no, vehicle_type, driver_name, cargo, note)
    values (v_id, i, upper(regexp_replace(btrim(l->>'plate_no'), '\s+', '', 'g')), coalesce(btrim(l->>'vehicle_type'), ''),
            coalesce(btrim(l->>'driver_name'), ''), coalesce(btrim(l->>'cargo'), ''), coalesce(btrim(l->>'note'), ''));
  end loop;
  return v_id;
end $$;

-- Gửi duyệt: Nháp → Chờ duyệt
create or replace function public.submit_gate_pass(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare g gate_passes;
begin
  select * into g from gate_passes where id = p_id for update;
  if not found or not can_write_company(g.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if g.status <> 'draft' then raise exception 'GP_BAD_STATUS' using errcode = 'P0001'; end if;
  update gate_passes set status = 'submitted', submitted_at = now() where id = p_id;
end $$;

-- Duyệt / trả lại: chỉ người có vai trò duyệt, giấy đang Chờ duyệt. Trả lại cần lý do.
create or replace function public.decide_gate_pass(p_id uuid, p_approve boolean, p_note text default '') returns void
language plpgsql security definer set search_path = public as $$
declare g gate_passes;
begin
  if not has_role('approver') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  select * into g from gate_passes where id = p_id for update;
  if not found then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if g.status <> 'submitted' then raise exception 'GP_BAD_STATUS' using errcode = 'P0001'; end if;
  if not p_approve and nullif(btrim(p_note), '') is null then raise exception 'VALIDATION' using errcode = 'P0001'; end if;
  update gate_passes set
    status = case when p_approve then 'approved' else 'rejected' end::gate_pass_status,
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
grant execute on function public.decide_gate_pass(uuid, boolean, text) to authenticated;
grant execute on function public.cancel_gate_pass(uuid) to authenticated;
