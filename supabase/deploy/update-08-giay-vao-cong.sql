-- Cập nhật đợt 8 (2026-11-28): Thủ tục > Giấy vào cổng theo mẫu LP1PP. Dán vào Supabase SQL Editor và bấm Run. Chạy lại nhiều lần vẫn an toàn.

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
