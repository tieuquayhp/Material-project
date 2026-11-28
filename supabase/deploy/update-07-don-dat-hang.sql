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
