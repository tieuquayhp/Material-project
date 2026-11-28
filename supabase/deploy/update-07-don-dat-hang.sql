-- Cập nhật đợt 7 (2026-11-28): đơn đặt hàng. Dán vào Supabase SQL Editor và bấm Run. Chạy lại nhiều lần vẫn an toàn.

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

-- Nhập 20 đơn đặt hàng cũ từ trang web cũ (số nhận lấy từ phiếu nhập kho gắn đơn). Chạy lại vẫn an toàn.
begin;
create temp table _po (oid text, po_no text, seq int, d date, giao date, pdn text, pdn_so text, cty text, ncc text, note text, info jsonb) on commit drop;
insert into _po values
('dhmv4p7czbd4w','ĐH-0002',2,'2026-10-01'::date,'2026-10-11'::date,'rec28fdJNYjtEf','101/ BĐVĐ','VD','CongHieu',null,'{}'::jsonb),
('dhmv4pgphik0d','ĐH-0003',3,'2026-10-12'::date,'2026-10-15'::date,'reczz28KRt25O8yh','111/ BĐVĐ','VD','TamHoaPhat',null,'{"dd": "Ấp Thạnh Đức, xã Đại Ngãi, thành phố Cần Thơ", "dot": "02", "hd": "", "loai": "", "nn": "Trương Minh Thưởng", "sdt": "0859000544", "tg": "Từ ngày 13/10/2026"}'::jsonb),
('dhmv60lq2ip5v','ĐH-0004',4,'2026-10-13'::date,'2026-10-15'::date,'webmv60bodaqr5q','113/BĐVĐ','VD','GPS',null,'{}'::jsonb),
('dhmv60mv350f9','ĐH-0005',5,'2026-10-13'::date,'2026-10-15'::date,'webmv60bodaqr5q','113/BĐVĐ','VD','DangLe',null,'{}'::jsonb),
('dhmv7togfpsn3','ĐH-0006',6,'2026-10-14'::date,'2026-10-14'::date,'webmv7snh9x0z3t','114/ BĐVĐ','VD','HoaiThanh',null,'{}'::jsonb),
('dhmv7yuwzs0l3','ĐH-0007',7,'2026-10-14'::date,'2026-10-10'::date,'reczz28K2MbjdLIS','21/ BĐMT','MT','NgocGiau',null,'{}'::jsonb),
('dhmv8wu5wsbkq','ĐH-0008',8,'2026-10-02'::date,'2026-10-14'::date,'reczz28HDI3Bqdgw','19/ BĐMT','MT','TamHoaPhat',null,'{}'::jsonb),
('dhmvf0wje61s8','ĐH-0009',9,'2026-10-19'::date,'2026-10-24'::date,'webmvexh673i6kc','23/BĐMT','MT','DatViet',null,'{"dd": "Ấp Thạnh Đức, xã Đại Ngãi, thành phố Cần Thơ", "dot": "07", "hd": "13.06/2026/HĐNT/BDCC-ĐV", "loai": "Ván ép phủ phim", "nn": "Trương Minh Thưởng", "sdt": "0859000544", "tg": "Từ ngày 20/10/2026"}'::jsonb),
('dhmvf0z95qqfp','ĐH-0010',10,'2026-10-19'::date,'2026-10-24'::date,'webmvexh673i6kc','23/BĐMT','MT','AnNam',null,'{"dd": "Ấp Thạnh Đức, xã Đại Ngãi, thành phố Cần Thơ", "dot": "01", "hd": "", "loai": "aa", "nn": "Hà Tuấn Kiệt", "sdt": "0398016274", "tg": "Từ ngày 24/10/2026"}'::jsonb),
('dhmvfy2wzvvii','ĐH-0011',11,'2026-10-20'::date,'2026-10-19'::date,'webmv9emlyr0067','115/ BĐVĐ','VD','SongThin',null,'{}'::jsonb),
('dhmvfy5cb61j6','ĐH-0012',12,'2026-10-20'::date,'2026-10-19'::date,'webmvbubs6gvg19','117/ BĐVĐ','VD','LinhPhuong',null,'{}'::jsonb),
('dhmvfy9k1lehq','ĐH-0013',13,'2026-10-20'::date,'2026-10-19'::date,'reczz28K2MbjdLIS','21/ BĐMT','MT','HungAnh',null,'{}'::jsonb),
('dhmvfybsv5kei','ĐH-0014',14,'2026-10-20'::date,'2026-10-19'::date,'reczz28KmTGMIGLs','127/ TV','TV','HungAnh',null,'{}'::jsonb),
('dhmvg2h9grghu','ĐH-0015',15,'2026-10-20'::date,'2026-10-24'::date,'webmvexh673i6kc','23/BĐMT','MT','TamHoaPhat',null,'{}'::jsonb),
('dhmvgeedeeen5','ĐH-0016',16,'2026-10-20'::date,'2026-10-23'::date,'webmvge8y8oax4e','118/BĐVĐ','VD','GPS',null,'{}'::jsonb),
('dhmvhikqcmwj7','ĐH-0017',17,'2026-10-21'::date,'2026-10-17'::date,'webmv7xinb16xlx','128/ TV','TV','TamHoaPhat',null,'{}'::jsonb),
('dhmvszzwcmne9','ĐH-0018',18,'2026-10-29'::date,'2026-11-03'::date,'webmvqisvxwkh7m','134/TV','TV','GPS',null,'{}'::jsonb),
('dhmw0bj4assdy','ĐH-0019',19,'2026-11-01'::date,'2026-11-04'::date,'webmvvqjtyrhn1m','135/TV','TV','SongThin',null,'{}'::jsonb),
('dhmw0blwso45r','ĐH-0020',20,'2026-10-30'::date,'2026-10-30'::date,'webmvvqjtyrhn1m','135/TV','TV','HoaiThanh',null,'{}'::jsonb),
('dhmwg1hlfsetm','ĐH-0021',21,'2026-11-12'::date,'2026-11-13'::date,'webmwfpk9t6t7wx','138/TV','TV','DatViet',null,'{}'::jsonb);
create temp table _pol (oid text, n int, ma text, name text, unit text, qty numeric, recv numeric, price numeric, note text) on commit drop;
insert into _pol values
('dhmv4p7czbd4w',1,'VLXD0185','Bịt đầu sóng dương','Cái',5000,5000.0,5741::numeric,null),
('dhmv4pgphik0d',1,'VLXD0025','Mâm giàn giáo kẽm','Cái',2000,1200.0,225000::numeric,null),
('dhmv60lq2ip5v',1,'VLXD0104','GPS Grout M60 (vữa rót không có ngót gốc xi măng mác 60','Kg',2500,2500.0,null::numeric,null),
('dhmv60mv350f9',1,'VLXD0033','Gạch Block KT: 20(19x19x39)cm','Viên',3125,0,null::numeric,null),
('dhmv7togfpsn3',1,'VLXD0143','Thép cuộn D8 CB300V','Kg',860,860.0,null::numeric,null),
('dhmv7togfpsn3',2,'VLXD0215','Xi măng trắng','Bao',5,5.0,null::numeric,null),
('dhmv7togfpsn3',3,'VLXD0167','Xi măng Hà Tiên PCB40','Bao',70,70.0,null::numeric,null),
('dhmv7togfpsn3',4,'VLXD0166','Cát vàng','M3',10,10.0,null::numeric,null),
('dhmv7yuwzs0l3',1,'VLXD0405','Máy xịt nước áp lực 3HP (Bao gồm dây 30md+vòi xịt rửa + dây coro+buli+dàn khung sắt)','Bộ',1,1.0,null::numeric,null),
('dhmv7yuwzs0l3',2,'VLXD0327','Đầu bơm bùn','Cái',4,4.0,null::numeric,null),
('dhmv7yuwzs0l3',3,'VLXD0406','Dây bơm vải D80mm','Mét',200,200.0,null::numeric,null),
('dhmv8wu5wsbkq',1,'VLXD0024','Giàn giáo kẽm 1,7m có đầu dày 2,0mm trọng lượng 12kg','Khung',400,400.0,null::numeric,null),
('dhmv8wu5wsbkq',2,'VLXD0025','Mâm giàn giáo kẽm','Cái',500,500.0,null::numeric,null),
('dhmvf0wje61s8',1,'VLXD0170','Ván film 1220x2440 dày 15mm logo Hoàn Châu','Tấm',300,300.0,null::numeric,null),
('dhmvf0z95qqfp',1,'VLXD0352','Que hàn kobe LB52-14- 4.0mm','Kg',300,300.0,null::numeric,null),
('dhmvf0z95qqfp',2,'VLXD0407','Que hàn 2,6mm','Kg',20,20.0,null::numeric,null),
('dhmvfy2wzvvii',1,'VLXD0059','Thép cây D10 CB400/500V','Kg',22234,22234.0,null::numeric,null),
('dhmvfy2wzvvii',2,'VLXD0061','Thép cây D20 CB400/500V','Kg',9999,9999.0,null::numeric,null),
('dhmvfy5cb61j6',1,'VLXD0033','Gạch Block KT: 20(19x19x39)cm','Viên',1650,1650.0,null::numeric,null),
('dhmvfy9k1lehq',1,'VLXD0333','Đầu bịt PVC-u ISO DN110 PN6','Cái',28,28.0,null::numeric,null),
('dhmvfy9k1lehq',2,'VLXD0361','Đầu bịt phun PVC-u ISO DN200 PN6','Cái',40,40.0,null::numeric,null),
('dhmvfy9k1lehq',3,'VLXD0331','Ống uPVC hệ mét ISO DN 110x2.7mm PN5-4m','Mét',16,16.0,null::numeric,null),
('dhmvfy9k1lehq',4,'VLXD0212','Ống uPVC hệ mét ISO DN200x3,9mm PN4-4m','Mét',968,968.0,null::numeric,null),
('dhmvfybsv5kei',1,'VLXD0332','Nối thẳng phun uPVC DN200 PN6','Cái',100,100.0,null::numeric,null),
('dhmvfybsv5kei',2,'VLXD0361','Đầu bịt phun PVC-u ISO DN200 PN6','Cái',100,100.0,null::numeric,null),
('dhmvg2h9grghu',1,'VLXD0076','Khóa cùm tĩnh D49','Cái',300,300.0,null::numeric,null),
('dhmvg2h9grghu',2,'VLXD0240','Thép hộp kẽm 50x50 dày 1,4mm dài 6m','Cây',400,400.0,null::numeric,null),
('dhmvg2h9grghu',3,'VLXD0409','Thép hộp kẽm 50x100 dày 1,8mm dài 6m','Cây',200,200.0,null::numeric,null),
('dhmvg2h9grghu',4,'VLXD0213','Thép ống tuýp kẽm D49 dày 1,8mm dài 6m','Cây',200,200.0,null::numeric,null),
('dhmvg2h9grghu',5,'VLXD0408','Ty ren D17 dài 2,5m','Cây',100,100.0,null::numeric,null),
('dhmvgeedeeen5',1,'VLXD0056','GPS MEMBRANE (màng nhũ tương chống thấm và đàn hồi gốc bitum)','Kg',240,240.0,null::numeric,null),
('dhmvgeedeeen5',2,'VLXD0263','GPS EROSTICK 3mm cát','Mét',780,780.0,null::numeric,null),
('dhmvhikqcmwj7',1,'VLXD0049','Thang giàn giáo mạ kẽm','Cái',100,100.0,null::numeric,null),
('dhmvszzwcmne9',1,'VLXD0056','GPS MEMBRANE (màng nhũ tương chống thấm và đàn hồi gốc bitum)','Kg',1000,1000.0,null::numeric,null),
('dhmw0bj4assdy',1,'VLXD0059','Thép cây D10 CB400/500V','Kg',13860,13860.0,null::numeric,null),
('dhmw0bj4assdy',2,'VLXD0060','Thép cây D16 CB400/500V','Kg',19965,19965.0,null::numeric,null),
('dhmw0blwso45r',1,'VLXD0067','Thép cuộn D6 CB240T','Kg',1000,1000.0,null::numeric,null),
('dhmwg1hlfsetm',1,'VLXD0170','Ván film 1220x2440 dày 15mm logo Hoàn Châu','Tấm',500,500.0,null::numeric,null);
insert into public.purchase_orders (po_no, po_seq, order_date, expected_date, company_id, request_id, supplier_id, note, print_info, legacy_key, created_by)
-- phiếu gốc không còn trong app thì vẫn nhập đơn, gắn theo công ty, ghi số phiếu cũ vào ghi chú
select p.po_no, p.seq, p.d, p.giao, coalesce(r.company_id, c.id), r.id, s.id,
  case when r.id is null and p.pdn_so <> '' then btrim(p.note || ' (PĐN cũ ' || p.pdn_so || ')') else p.note end,
  p.info, 'web:' || p.oid, null
from _po p left join public.requests r on r.legacy_id = p.pdn join public.companies c on c.code = p.cty
join public.suppliers s on s.code = p.ncc
on conflict (legacy_key) do nothing;
insert into public.purchase_order_lines (po_id, line_no, request_line_id, material_id, name, unit, qty_ordered, qty_received, unit_price, note)
select o.id, l.n,
  (select rl.id from public.request_lines rl where rl.request_id = o.request_id and lower(btrim(rl.name)) = lower(btrim(l.name)) order by rl.line_no limit 1),
  coalesce((select m.id from public.materials m where m.code = l.ma), (select m.id from public.materials m where lower(btrim(m.name)) = lower(btrim(l.name)) limit 1)),
  l.name, l.unit, l.qty, l.recv, l.price, l.note
from _pol l join public.purchase_orders o on o.legacy_key = 'web:' || l.oid
on conflict (po_id, line_no) do nothing;
update public.purchase_orders o set status = 'received'
where o.legacy_key like 'web:%' and not exists (select 1 from public.purchase_order_lines l where l.po_id = o.id and l.qty_received < l.qty_ordered);
select public.refresh_request_order_status(request_id) from (select distinct request_id from public.purchase_orders where legacy_key like 'web:%' and request_id is not null) x;
commit;
select count(*) as so_don, count(*) filter (where status = 'received') as da_nhan_du,
  (select count(*) from public.purchase_order_lines l join public.purchase_orders o on o.id = l.po_id where o.legacy_key like 'web:%') as so_dong
from public.purchase_orders where legacy_key like 'web:%';
