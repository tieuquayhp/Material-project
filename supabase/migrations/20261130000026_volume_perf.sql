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
