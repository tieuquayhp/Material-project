-- Spec 002 / US3: dashboard khối lượng — số liệu khớp tính tay, cờ cảnh báo, lọc kỳ, phạm vi công ty, bỏ dòng removed
reset role;
insert into public.suppliers (code, name) values ('T_VL', 'Công ty Thử Khối Lượng') on conflict (code) do nothing;
insert into public.materials (code, name, unit) values ('VL-1', 'Giày thử VL', 'Đôi'), ('VL-3', 'Găng thử VL', 'Đôi'),
  ('VL-4', 'Kính thử VL', 'Cái')
on conflict (code) do nothing;

create temp table t_v as
select (select id from public.companies where code = 'TV') tv, (select id from public.companies where code = 'VD') vd,
       (select id from public.suppliers where code = 'T_VL') sup,
       (select id from public.materials where code = 'VL-1') m1, (select id from public.materials where code = 'VL-3') m3,
       (select id from public.materials where code = 'VL-4') m4;
grant select on t_v to authenticated;

do $$
declare r t_v := (select t from t_v t); c1 uuid; c2 uuid; c3 uuid; po1 uuid; po2 uuid; po3 uuid;
begin
  insert into public.tracking_debit_lines (company_id, round_no, ma_ncc, supplier_name, supplier_id, item_name, occurrence, material_id,
                                           unit, doc_date, qty_period, qty_cum, amount_period, amount_cum, state)
  values
    (r.tv, 1, 'T_VL', 'Thử KL', r.sup, 'Giày VL', 1, r.m1, 'Đôi', '2026-08-01', 10, 10, 100, 100, 'active'),
    (r.tv, 2, 'T_VL', 'Thử KL', r.sup, 'Giày VL', 1, r.m1, 'Đôi', '2026-09-01', 5, 15, 50, 150, 'active'),
    (r.tv, 3, 'T_VL', 'Thử KL', r.sup, 'Giày VL', 1, r.m1, 'Đôi', null, 20, 35, 200, 350, 'active'),
    (r.tv, 3, 'T_VL', 'Thử KL', r.sup, 'Găng VL', 1, r.m3, 'Đôi', '2026-10-05', 4, 4, 40, 40, 'active'),
    (r.tv, 4, 'T_VL', 'Thử KL', r.sup, 'Giày VL', 1, r.m1, 'Đôi', '2026-11-01', 100, 135, 1000, 1350, 'removed'),
    (r.tv, 1, 'T_VL', 'Thử KL', r.sup, 'Giày VL khác tên', 1, r.m1, 'Đôi', '2026-08-01', 2, 2, 20, 20, 'active'),
    (r.tv, 1, 'T_VL', 'Thử KL', r.sup, 'Hàng lạ chưa ghép', 1, null, 'Cái', '2026-08-01', 1, 1, 9, 9, 'active'),
    (r.vd, 1, 'T_VL', 'Thử KL', r.sup, 'Giày VL', 1, r.m1, 'Đôi', '2026-08-03', 7, 7, 70, 70, 'active'),
    -- cột lũy kế trong file ghi sai (không cộng dồn): dashboard cộng các đợt
    (r.vd, 1, 'T_VL', 'Thử KL', r.sup, 'Găng VL', 1, r.m3, 'Đôi', '2026-08-03', 3, 3, 30, 30, 'active'),
    (r.vd, 2, 'T_VL', 'Thử KL', r.sup, 'Găng VL', 1, r.m3, 'Đôi', '2026-09-03', 4, 4, 40, 40, 'active');

  -- hợp đồng: HĐ1 chỉ TV, Giày 30 → TV vượt; HĐ2 không gắn công ty, Găng không giới hạn; HĐ3 chỉ VĐ, Giày 100
  insert into public.supplier_contracts (contract_no, supplier_id) values ('VL-HĐ1', r.sup) returning id into c1;
  insert into public.supplier_contracts (contract_no, supplier_id) values ('VL-HĐ2', r.sup) returning id into c2;
  insert into public.supplier_contracts (contract_no, supplier_id) values ('VL-HĐ3', r.sup) returning id into c3;
  insert into public.supplier_contract_companies values (c1, r.tv), (c3, r.vd);
  insert into public.supplier_contract_lines (contract_id, material_id, qty) values (c1, r.m1, 30), (c2, r.m3, null), (c3, r.m1, 100);

  insert into public.purchase_orders (po_no, company_id, supplier_id, order_date) values ('VL-PO1', r.tv, r.sup, '2026-08-15') returning id into po1;
  insert into public.purchase_orders (po_no, company_id, supplier_id, order_date, status) values ('VL-PO2', r.tv, r.sup, '2026-08-16', 'cancelled')
    returning id into po2;
  insert into public.purchase_orders (po_no, company_id, supplier_id, order_date) values ('VL-PO3', r.tv, r.sup, '2026-09-10') returning id into po3;
  insert into public.purchase_order_lines (po_id, line_no, material_id, name, unit, qty_ordered)
  values (po1, 1, r.m1, 'Giày thử VL', 'Đôi', 12), (po2, 1, r.m1, 'Giày thử VL', 'Đôi', 50), (po3, 1, r.m4, 'Kính thử VL', 'Cái', 3);
end $$;

-- quản trị: thấy cả TV và VĐ
select pg_temp.login('00000000-0000-0000-0000-0000000000c1');
do $$
declare r t_v := (select t from t_v t); x record;
begin
  select * into x from public.volume_summary(p_supplier => r.sup) where company_id = r.tv and material_id = r.m1;
  assert x.qty_supplied_cum = 37, 'lũy kế TV Giày = 35 + 2 (bỏ dòng removed) ' || x.qty_supplied_cum;
  assert x.amount_cum = 370, 'giá trị lũy kế ' || x.amount_cum;
  assert x.last_round = 3 and x.last_doc_date = '2026-10-05', 'đợt cuối và ngày (lấy ngày của đợt khi dòng trống ngày)';
  assert x.qty_ordered = 12, 'đã đặt (bỏ đơn huỷ) ' || x.qty_ordered;
  assert x.qty_contract = 30 and x.qty_remaining = -7 and x.flag = 'over', 'vượt hợp đồng ' || x.flag;
  assert x.qty_in_period is null, 'không lọc kỳ';

  select * into x from public.volume_summary(p_supplier => r.sup) where company_id = r.vd and material_id = r.m1;
  assert x.qty_supplied_cum = 7 and x.qty_contract = 100 and x.qty_remaining = 93 and x.flag = 'ok', 'VĐ trong hợp đồng';

  select * into x from public.volume_summary(p_supplier => r.sup) where company_id = r.tv and material_id = r.m3;
  assert x.flag = 'unlimited' and x.qty_contract is null and x.qty_remaining is null, 'không giới hạn';

  select * into x from public.volume_summary(p_supplier => r.sup) where company_id = r.tv and material_id is null;
  assert x.flag = 'outside_contract' and x.item_name = 'Hàng lạ chưa ghép' and x.qty_supplied_cum = 1, 'chưa ghép vật tư';

  select * into x from public.volume_summary(p_supplier => r.sup) where company_id = r.tv and material_id = r.m4;
  assert x.qty_supplied_cum = 0 and x.qty_ordered = 3 and x.flag = 'outside_contract', 'chỉ có đơn đặt hàng';

  select * into x from public.volume_summary(p_supplier => r.sup) where company_id = r.vd and material_id = r.m3;
  assert x.qty_supplied_cum = 7 and x.amount_cum = 70, 'cộng các đợt, không lấy cột lũy kế ' || x.qty_supplied_cum;

  assert (select count(*) from public.volume_summary(p_supplier => r.sup)) = 6, 'số dòng';
  assert (select count(*) from public.volume_summary(p_supplier => r.sup, p_company => r.vd)) = 2, 'lọc công ty';
  assert (select count(*) from public.volume_summary(p_material => r.m3)) = 2, 'lọc vật tư';
  -- lọc hợp đồng HĐ1: chỉ Giày của NCC này (cả hai công ty)
  assert (select count(*) from public.volume_summary(p_contract => (select id from public.supplier_contracts where contract_no = 'VL-HĐ1'))) = 2,
    'lọc hợp đồng';

  -- lọc kỳ tháng 9: phát sinh trong kỳ 5, lũy kế đến cuối kỳ 15 + 2
  select * into x from public.volume_summary('2026-09-01', '2026-09-30', r.sup) where company_id = r.tv and material_id = r.m1;
  assert x.qty_in_period = 5 and x.qty_supplied_cum = 17 and x.last_round = 2, 'lọc kỳ ' || x.qty_in_period || '/' || x.qty_supplied_cum;
  assert x.qty_ordered = 0 and x.flag = 'ok', 'đơn đặt ngoài kỳ không tính';
  select * into x from public.volume_summary('2026-09-01', '2026-09-30', r.sup) where company_id = r.tv and material_id = r.m4;
  assert x.qty_ordered = 3 and x.qty_in_period = 0, 'đơn trong kỳ';
  assert (select count(*) from public.volume_summary_v where supplier_id = r.sup) = 6, 'view';
end $$;

-- Lập TV chỉ thấy TV, Lập VĐ chỉ thấy VĐ
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
do $$ begin
  assert (select count(*) from public.volume_summary(p_supplier => (select sup from t_v))) = 4, 'Lập TV thấy 4 dòng TV';
  assert not exists (select 1 from public.volume_summary() where company_id = (select vd from t_v)), 'Lập TV không thấy VĐ';
end $$;
select pg_temp.login('00000000-0000-0000-0000-0000000000a2');
do $$
declare x record;
begin
  assert (select count(*) from public.volume_summary(p_supplier => (select sup from t_v))) = 2, 'Lập VĐ thấy 2 dòng';
  assert (select bool_and(company_code = 'VD') from public.volume_summary(p_supplier => (select sup from t_v))), 'chỉ dòng VĐ';
end $$;
reset role;
