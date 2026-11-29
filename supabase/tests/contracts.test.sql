-- Spec 002 / US2: hợp đồng NCC — trùng số, phụ lục, trạng thái, khối lượng hiệu lực, gắn đơn đặt hàng, huỷ, quyền,
-- tạo hợp đồng nguyên tắc từ ncc_info khi nạp tracking
reset role;
insert into public.suppliers (code, name) values ('T_AN', 'Công ty TNHH Thử An Nam'), ('T_B', 'Công ty Thử Bình')
on conflict (code) do nothing;
insert into public.materials (code, name, unit) values ('TK-GIAY', 'Giầy bảo hộ thử BH08', 'Đôi'), ('TK-MU', 'Mũ thử N20', 'Cái'),
  ('TK-DAY', 'Dây an toàn thử', 'Bộ')
on conflict (code) do nothing;

create or replace function pg_temp.expect_err(sql text, code text) returns void language plpgsql as $$
begin
  execute sql;
  raise exception 'phải lỗi %', code;
exception when others then
  if sqlerrm <> code then raise exception 'mong lỗi %, nhận %', code, sqlerrm; end if;
end $$;

create temp table t_c (k text primary key, id uuid);
grant all on t_c to authenticated;

-- không có cột đơn giá
do $$ begin
  assert not exists (select 1 from information_schema.columns
                     where table_schema = 'public' and table_name like 'supplier_contract%'
                       and (column_name like '%price%' or column_name like '%amount%')), 'không lưu đơn giá';
end $$;

-- Lập phiếu (chỉ contracts.view) không lưu được hợp đồng
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
select pg_temp.expect_err($s$select public.save_contract(jsonb_build_object('contract_no', 'X', 'supplier_id',
  (select id from public.suppliers where code = 'T_AN')))$s$, 'NOT_ALLOWED');

select pg_temp.login('00000000-0000-0000-0000-0000000000c1');
do $$
declare tv uuid := (select id from public.companies where code = 'TV');
        an uuid := (select id from public.suppliers where code = 'T_AN');
        giay uuid := (select id from public.materials where code = 'TK-GIAY');
        mu uuid := (select id from public.materials where code = 'TK-MU');
        day uuid := (select id from public.materials where code = 'TK-DAY');
        v_id uuid;
begin
  v_id := public.save_contract(jsonb_build_object(
    'contract_no', 'HĐNT-01/2026', 'kind', 'framework', 'supplier_id', an, 'signed_date', '2026-01-05',
    'valid_from', '2026-01-05', 'valid_to', (current_date + 200)::text, 'company_ids', jsonb_build_array(tv),
    'lines', jsonb_build_array(jsonb_build_object('material_id', giay, 'qty', 100),
                               jsonb_build_object('material_id', mu, 'qty', ''),
                               jsonb_build_object('material_id', day, 'unit', 'Cái', 'qty', null))));
  insert into t_c values ('hd', v_id);
  assert (select count(*) from public.supplier_contract_lines where contract_id = v_id) = 3, '3 dòng vật tư';
  assert (select unit from public.supplier_contract_lines where contract_id = v_id and material_id = giay) = 'Đôi', 'ĐVT mặc định';
  assert (select unit from public.supplier_contract_lines where contract_id = v_id and material_id = day) = 'Cái', 'ĐVT nhập tay';
  assert (select status from public.supplier_contracts_v where id = v_id) = 'active', 'đang hiệu lực';
  assert public.contract_qty(an, tv, giay) = 100, 'khối lượng gốc';
  assert public.contract_qty(an, tv, mu) is null, 'không giới hạn';
  assert public.contract_qty(an, (select id from public.companies where code = 'VD'), giay) = -1, 'không áp dụng cho VĐ';
  assert exists (select 1 from public.audit_log where table_name = 'supplier_contracts' and row_id = v_id and action = 'insert'),
    'nhật ký tạo';
end $$;

-- trùng số (so theo vn_fold: hoa thường, dấu)
select pg_temp.expect_err($s$select public.save_contract(jsonb_build_object('contract_no', 'hdnt-01/2026', 'supplier_id',
  (select id from public.suppliers where code = 'T_B')))$s$, 'CONTRACT_DUPLICATE_NO');
-- phụ lục: thiếu gốc, gốc khác NCC
select pg_temp.expect_err($s$select public.save_contract(jsonb_build_object('contract_no', 'PL-00', 'kind', 'appendix',
  'supplier_id', (select id from public.suppliers where code = 'T_AN')))$s$, 'CONTRACT_APPENDIX_PARENT');
select pg_temp.expect_err($s$select public.save_contract(jsonb_build_object('contract_no', 'PL-00', 'kind', 'appendix',
  'parent_id', (select id from t_c where k = 'hd'), 'supplier_id', (select id from public.suppliers where code = 'T_B')))$s$,
  'CONTRACT_APPENDIX_PARENT');
-- ngày hết hạn trước ngày hiệu lực
select pg_temp.expect_err($s$select public.save_contract(jsonb_build_object('contract_no', 'HD-SAI-NGAY', 'supplier_id',
  (select id from public.suppliers where code = 'T_B'), 'valid_from', '2026-05-01', 'valid_to', '2026-04-01'))$s$, 'VALIDATION');

do $$
declare tv uuid := (select id from public.companies where code = 'TV');
        an uuid := (select id from public.suppliers where code = 'T_AN');
        giay uuid := (select id from public.materials where code = 'TK-GIAY');
        v_pl uuid; v_free uuid;
begin
  -- phụ lục cộng thêm khối lượng
  v_pl := public.save_contract(jsonb_build_object('contract_no', 'PL-01', 'kind', 'appendix', 'parent_id', (select id from t_c where k = 'hd'),
    'supplier_id', an, 'company_ids', jsonb_build_array(tv), 'lines', jsonb_build_array(jsonb_build_object('material_id', giay, 'qty', 50))));
  insert into t_c values ('pl', v_pl);
  assert (select parent_no from public.supplier_contracts_v where id = v_pl) = 'HĐNT-01/2026', 'số hợp đồng gốc';
  assert public.contract_qty(an, tv, giay) = 150, 'gốc + phụ lục';
  -- hợp đồng không gắn công ty: mọi công ty xem được
  v_free := public.save_contract(jsonb_build_object('contract_no', 'HĐMB-02', 'kind', 'sale',
    'supplier_id', (select id from public.suppliers where code = 'T_B')));
  insert into t_c values ('free', v_free);
  -- sửa: đổi dòng (bỏ Dây), giữ hợp đồng
  perform public.save_contract(jsonb_build_object('id', (select id from t_c where k = 'hd'), 'contract_no', 'HĐNT-01/2026',
    'kind', 'framework', 'supplier_id', an, 'valid_from', '2026-01-05', 'valid_to', (current_date + 200)::text,
    'company_ids', jsonb_build_array(tv),
    'lines', jsonb_build_array(jsonb_build_object('material_id', giay, 'qty', 120),
                               jsonb_build_object('material_id', (select id from public.materials where code = 'TK-MU')))));
  assert (select count(*) from public.supplier_contract_lines where contract_id = (select id from t_c where k = 'hd')) = 2, 'còn 2 dòng';
  assert public.contract_qty(an, tv, giay) = 170, 'khối lượng sau sửa';
end $$;

-- trạng thái theo ngày và cài đặt số ngày sắp hết hạn
reset role;
do $$
declare v uuid := (select id from t_c where k = 'free');
begin
  update public.supplier_contracts set valid_from = current_date + 3, valid_to = null where id = v;
  assert (select status from public.supplier_contracts_v where id = v) = 'not_started', 'chưa hiệu lực';
  update public.supplier_contracts set valid_from = current_date - 30, valid_to = current_date - 1 where id = v;
  assert (select status from public.supplier_contracts_v where id = v) = 'expired', 'hết hiệu lực';
  update public.supplier_contracts set valid_to = current_date + 10 where id = v;
  assert (select status from public.supplier_contracts_v where id = v) = 'expiring', 'sắp hết hạn (30 ngày)';
  update public.app_settings set value = '5' where key = 'contract_expiring_days';
  assert (select status from public.supplier_contracts_v where id = v) = 'active', 'cài 5 ngày → còn hiệu lực';
  update public.app_settings set value = '30' where key = 'contract_expiring_days';
  update public.supplier_contracts set valid_from = null, valid_to = null where id = v;
  -- hợp đồng gốc hết hạn → chỉ còn khối lượng phụ lục
  update public.supplier_contracts set valid_to = current_date - 1, valid_from = current_date - 60 where id = (select id from t_c where k = 'hd');
  assert public.contract_qty((select id from public.suppliers where code = 'T_AN'), (select id from public.companies where code = 'TV'),
                             (select id from public.materials where code = 'TK-GIAY')) = 50, 'gốc hết hạn';
  update public.supplier_contracts set valid_to = current_date + 200 where id = (select id from t_c where k = 'hd');

  -- đơn đặt hàng mẫu: một của T_AN, một của T_B (công ty TV)
  insert into public.purchase_orders (po_no, company_id, supplier_id)
  values ('T-PO-AN', (select id from public.companies where code = 'TV'), (select id from public.suppliers where code = 'T_AN')),
         ('T-PO-B', (select id from public.companies where code = 'TV'), (select id from public.suppliers where code = 'T_B'))
  on conflict (po_no) do nothing;
end $$;

-- quyền xem theo công ty: Lập TV thấy hợp đồng TV + hợp đồng không gắn công ty; Lập VĐ chỉ thấy hợp đồng không gắn công ty
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
do $$ begin
  assert (select count(*) from public.supplier_contracts_v where contract_no in ('HĐNT-01/2026', 'PL-01', 'HĐMB-02')) = 3, 'Lập TV thấy 3';
  assert (select count(*) from public.supplier_contract_lines l join public.supplier_contracts c on c.id = l.contract_id
          where c.contract_no = 'HĐNT-01/2026') = 2, 'Lập TV thấy dòng';
end $$;
-- Lập TV gắn đơn của công ty mình: khác NCC bị chặn, cùng NCC được
select pg_temp.expect_err($s$select public.link_po_contract((select id from public.purchase_orders where po_no = 'T-PO-B'),
  (select id from t_c where k = 'hd'))$s$, 'CONTRACT_SUPPLIER_MISMATCH');
select public.link_po_contract((select id from public.purchase_orders where po_no = 'T-PO-AN'), (select id from t_c where k = 'hd'));
do $$ begin
  assert (select contract_id from public.purchase_orders where po_no = 'T-PO-AN') = (select id from t_c where k = 'hd'), 'đã gắn';
end $$;
select pg_temp.login('00000000-0000-0000-0000-0000000000a2');
do $$ begin
  assert (select count(*) from public.supplier_contracts_v where contract_no in ('HĐNT-01/2026', 'PL-01', 'HĐMB-02')) = 1, 'Lập VĐ thấy 1';
  assert not exists (select 1 from public.supplier_contract_lines l join public.supplier_contracts c on c.id = l.contract_id
                     where c.contract_no = 'HĐNT-01/2026'), 'Lập VĐ không thấy dòng';
end $$;
-- Lập VĐ không gắn được đơn của TV
select pg_temp.expect_err($s$select public.link_po_contract((select id from public.purchase_orders where po_no = 'T-PO-AN'), null)$s$, 'NOT_ALLOWED');

-- huỷ mềm: vẫn còn bản ghi, trạng thái cancelled, có nhật ký; không gắn đơn mới vào hợp đồng đã huỷ
select pg_temp.login('00000000-0000-0000-0000-0000000000c1');
select public.cancel_contract((select id from t_c where k = 'free'), 'nhập nhầm');
do $$
declare v uuid := (select id from t_c where k = 'free');
begin
  assert (select status from public.supplier_contracts_v where id = v) = 'cancelled', 'đã huỷ';
  assert (select cancel_reason from public.supplier_contracts where id = v) = 'nhập nhầm', 'lý do huỷ';
  assert exists (select 1 from public.audit_log where table_name = 'supplier_contracts' and row_id = v and action = 'update'
                 and new->>'cancelled_at' is not null), 'nhật ký huỷ';
end $$;
select pg_temp.expect_err($s$select public.link_po_contract((select id from public.purchase_orders where po_no = 'T-PO-B'),
  (select id from t_c where k = 'free'))$s$, 'CONTRACT_SUPPLIER_MISMATCH');
select pg_temp.expect_err($s$select public.cancel_contract((select id from t_c where k = 'free'), 'lần 2')$s$, 'NOT_ALLOWED');

-- file scan: thêm theo thư mục hợp đồng, xoá chỉ đánh dấu
do $$
declare v uuid := (select id from t_c where k = 'hd'); f uuid;
begin
  insert into public.supplier_contract_files (contract_id, storage_path, file_name, mime, size)
  values (v, v::text || '/a-scan.pdf', 'scan.pdf', 'application/pdf', 1000) returning id into f;
  perform public.delete_contract_file(f);
  assert not exists (select 1 from public.supplier_contract_files where id = f), 'ẩn sau khi xoá';
end $$;
reset role;
do $$ begin
  assert (select count(*) from public.supplier_contract_files where deleted_at is not null) = 1, 'còn bản ghi đã xoá';
end $$;

-- Nạp tracking: tạo hợp đồng nguyên tắc từ ncc_info khi người dùng chọn (R9)
select pg_temp.login('00000000-0000-0000-0000-0000000000c1');
do $$
declare pv jsonb; r jsonb; v_id uuid;
begin
  pv := public.tracking_import_stage((select v from t_p where k = 'p1'));
  assert pv->'nccInfo'->0->'createContract'->>'contractNo' = '07/HĐNT', 'đề xuất số hợp đồng ' || (pv->'nccInfo')::text;
  assert (pv->'nccInfo'->0->'createContract'->>'exists')::boolean = false, 'chưa có hợp đồng';
  r := public.tracking_import_apply((pv->>'importId')::bigint,
         '{"nccInfo":[{"maNcc":"T_AN","fill":[],"createContract":true}]}'::jsonb);
  assert (r->>'ok')::boolean, 'áp dụng ' || r::text;
  assert (r->'summary'->>'contracts')::int = 1, 'đã tạo 1 hợp đồng';
  select id into v_id from public.supplier_contracts where contract_no = '07/HĐNT';
  assert (select kind || '/' || source || '/' || signed_date::text from public.supplier_contracts where id = v_id)
         = 'framework/ncc_info/2026-07-07', 'loại, nguồn, ngày ký';
  assert (select count(*) from public.supplier_contract_companies where contract_id = v_id) = 2, 'áp dụng TV và VĐ';
  -- nạp lại: đã có hợp đồng, không tạo trùng
  pv := public.tracking_import_stage((select v from t_p where k = 'p1'));
  assert (pv->'nccInfo'->0->'createContract'->>'exists')::boolean, 'đã có hợp đồng';
  r := public.tracking_import_apply((pv->>'importId')::bigint,
         '{"nccInfo":[{"maNcc":"T_AN","fill":[],"createContract":true}]}'::jsonb);
  assert (r->'summary'->>'contracts')::int = 0 and (select count(*) from public.supplier_contracts where no_key = public.vn_fold('07/HĐNT')) = 1,
    'không tạo trùng';
end $$;
reset role;
