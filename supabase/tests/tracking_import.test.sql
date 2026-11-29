-- Spec 002 / US1: nạp tracking — xem trước, áp dụng, nạp lại, không còn trong file, lỗi giữa chừng, quyền
reset role;
delete from public.material_baselines; -- bỏ dữ liệu thật nạp bởi update-14
insert into public.suppliers (code, name) values ('T_AN', 'Công ty TNHH Thử An Nam'), ('T_X', 'Công ty Thử Không Mã')
on conflict (code) do nothing;
update public.suppliers set address = '', tax_code = null, contact_name = 'Đã nhập tay' where code = 'T_AN';
insert into public.materials (code, name, unit) values ('TK-GIAY', 'Giầy bảo hộ thử BH08', 'Đôi'), ('TK-MU', 'Mũ thử N20', 'Cái')
on conflict (code) do nothing;

create temp table t_p (k text primary key, v jsonb);
grant all on t_p to authenticated;
-- P1: TV 4 dòng (1 NCC chưa có trong danh mục), VD 2 dòng trùng khoá; lần cấp TV 2 lần + VD 1 lần
insert into t_p values ('p1', $j${
  "fileName": "thu.zip", "storagePath": null,
  "versions": {"bao_no_TV": "tracking_bao_no_TV_v2.csv", "bao_no_VD": "tracking_bao_no_VD_v1.csv", "lan_cap": "tracking_lan_cap_hang_thau_phu_v3.csv"},
  "debitLines": [
    {"company":"TV","round":1,"maNcc":"T_AN","tenNcc":"Cong ty TNHH Thu An Nam","itemName":"Giày BH08 (đôi)","occurrence":1,"docDate":"2026-08-01","qtyPeriod":10,"qtyCum":10,"amountPeriod":100,"amountCum":100,"sourceRow":2},
    {"company":"TV","round":2,"maNcc":"T_AN","tenNcc":"Cong ty TNHH Thu An Nam","itemName":"Giày BH08 (đôi)","occurrence":1,"docDate":null,"qtyPeriod":5,"qtyCum":15,"amountPeriod":50,"amountCum":150,"sourceRow":3},
    {"company":"TV","round":2,"maNcc":"T_AN","tenNcc":"Cong ty TNHH Thu An Nam","itemName":"Mũ thử N20","occurrence":1,"docDate":"2026-09-02","qtyPeriod":3,"qtyCum":3,"amountPeriod":30,"amountCum":30,"sourceRow":4},
    {"company":"TV","round":1,"maNcc":"ZZ","tenNcc":"Cong ty Thu Khong Ma","itemName":"Cát thử ZZ","occurrence":1,"docDate":"2026-08-03","qtyPeriod":7,"qtyCum":7,"amountPeriod":70,"amountCum":70,"sourceRow":5},
    {"company":"VD","round":7,"maNcc":"T_AN","tenNcc":"Cong ty TNHH Thu An Nam","itemName":"Máy mài 1002A","occurrence":1,"docDate":"2026-10-04","qtyPeriod":1,"qtyCum":1,"amountPeriod":19,"amountCum":19,"sourceRow":2},
    {"company":"VD","round":7,"maNcc":"T_AN","tenNcc":"Cong ty TNHH Thu An Nam","itemName":"Máy  mài 1002A","occurrence":2,"docDate":"2026-10-04","qtyPeriod":15,"qtyCum":15,"amountPeriod":81,"amountCum":81,"sourceRow":3}
  ],
  "supplyEvents": [
    {"company":"TV","maNcc":"T_AN","tenNcc":"x","seqCum":1,"round":1,"seqInRound":1,"requestNo":"1/TV","requestDate":"2026-07-30","note":"","sourceRow":2},
    {"company":"TV","maNcc":"T_AN","tenNcc":"x","seqCum":2,"round":2,"seqInRound":1,"requestNo":"","requestDate":null,"note":"can doi chieu bia HSBN","sourceRow":3},
    {"company":"VD","maNcc":"T_AN","tenNcc":"x","seqCum":1,"round":7,"seqInRound":1,"requestNo":"9/BDVD","requestDate":"2026-10-01","note":"","sourceRow":4}
  ],
  "nccInfo": [{"maNcc":"T_AN","file":"ncc_info_T_AN.json","fullName":"Công ty TNHH Thử An Nam","address":"Hải Phòng","taxCode":"0123","representative":"Ông A – Giám đốc","contractNo":"07/HĐNT","contractSignedDate":"2026-07-07","note":"cần xác nhận ngày ký"}],
  "catalog": [{"maNcc":"T_AN","file":"danh_muc_vat_tu_T_AN.json","standardName":"Giầy bảo hộ thử BH08","unit":"Đôi","aliases":["Giày BH08 (đôi)"]}],
  "warnings": [{"file":"tracking_bao_no_TV_v2.csv","row":3,"code":"empty_date","message":"ngày trống"}]
}$j$);
-- P2: bỏ dòng Mũ (TV) và lần cấp TV thứ 2, không có file VĐ
insert into t_p select 'p2', jsonb_set(jsonb_set(jsonb_set(v,
  '{debitLines}', (select jsonb_agg(e) from jsonb_array_elements(v->'debitLines') e where e->>'company' = 'TV' and e->>'itemName' <> 'Mũ thử N20')),
  '{supplyEvents}', (select jsonb_agg(e) from jsonb_array_elements(v->'supplyEvents') e where not (e->>'company' = 'TV' and e->>'seqCum' = '2'))),
  '{versions}', '{"bao_no_TV": "tracking_bao_no_TV_v3.csv", "lan_cap": "tracking_lan_cap_hang_thau_phu_v4.csv"}')
from t_p where k = 'p1';
-- P3: lần cấp trùng khoá
insert into t_p select 'p3', jsonb_set(v, '{supplyEvents}', (v->'supplyEvents') || jsonb_build_array((v->'supplyEvents'->0) || '{"sourceRow": 9}'))
from t_p where k = 'p1';

-- người không có quyền tracking.import
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
do $$ begin
  perform public.tracking_import_stage((select v from t_p where k = 'p1'));
  raise exception 'phải bị chặn';
exception when insufficient_privilege then null;
end $$;

select pg_temp.login('00000000-0000-0000-0000-0000000000c1');
create temp table t_r (k text primary key, v jsonb);
do $$
declare pv jsonb; r jsonb; tv uuid := (select id from public.companies where code = 'TV');
        vd uuid := (select id from public.companies where code = 'VD'); an uuid := (select id from public.suppliers where code = 'T_AN');
begin
  -- 1. xem trước: chưa ghi bảng thật
  pv := public.tracking_import_stage((select v from t_p where k = 'p1'));
  assert pv->'debitLines' = '{"new":6,"changed":0,"unchanged":0,"removed":0}', 'đếm dòng mới ' || (pv->'debitLines')::text;
  assert pv->'supplyEvents' = '{"new":3,"changed":0,"unchanged":0,"removed":0}', 'đếm lần cấp mới';
  assert (select count(*) from public.tracking_debit_lines) = 0, 'xem trước chưa ghi';
  assert jsonb_array_length(pv->'unmatchedSuppliers') = 1 and pv->'unmatchedSuppliers'->0->>'maNcc' = 'ZZ', 'ZZ chưa ghép';
  assert pv->'unmatchedSuppliers'->0->'suggestion'->>'name' = 'Công ty Thử Không Mã', 'gợi ý theo tên ' || (pv->'unmatchedSuppliers')::text;
  -- Giày khớp qua danh_muc (alias → tên chuẩn), Mũ khớp tên; Cát thử ZZ và Máy mài chưa khớp
  assert (select array_agg(x->>'itemName' order by x->>'itemName') from jsonb_array_elements(pv->'unmatchedMaterials') x)
         = '{"Cát thử ZZ","Máy mài 1002A"}', 'vật tư chưa khớp ' || (pv->'unmatchedMaterials')::text;
  assert pv->'nccInfo'->0->'fillFields' = '["address", "tax_code", "contract_no"]', 'chỉ trường trống ' || (pv->'nccInfo')::text;
  assert jsonb_array_length(pv->'warnings') = 1 and jsonb_array_length(pv->'blockingErrors') = 0, 'cảnh báo';

  -- ghép tay NCC ZZ và vật tư Cát thử ZZ
  pv := public.tracking_map_suppliers((pv->>'importId')::bigint,
          jsonb_build_array(jsonb_build_object('maNcc', 'ZZ', 'supplierId', (select id from public.suppliers where code = 'T_X'))));
  assert jsonb_array_length(pv->'unmatchedSuppliers') = 0, 'đã ghép NCC';
  pv := public.tracking_map_materials((pv->>'importId')::bigint,
          jsonb_build_array(jsonb_build_object('maNcc', 'ZZ', 'itemName', 'Cát thử ZZ', 'materialId', (select id from public.materials where code = 'TK-MU'))));
  assert jsonb_array_length(pv->'unmatchedMaterials') = 1, 'đã ghép vật tư';

  -- 2. áp dụng
  r := public.tracking_import_apply((pv->>'importId')::bigint,
         '{"nccInfo":[{"maNcc":"T_AN","fill":["address","tax_code","contact_name"],"createContract":false}]}');
  assert (r->>'ok')::boolean, 'áp dụng ' || r::text;
  assert (select count(*) from public.tracking_debit_lines where state = 'active') = 6, '6 dòng báo nợ';
  assert (select count(*) from public.tracking_supply_events where state = 'active') = 3, '3 lần cấp';
  assert (select needs_check from public.tracking_supply_events where company_id = tv and seq_cum = 2), 'cần đối chiếu';
  assert not (select needs_check from public.tracking_supply_events where company_id = tv and seq_cum = 1), 'không cần kiểm tra';
  assert (select array_agg(occurrence order by occurrence) from public.tracking_debit_lines where company_id = vd) = '{1,2}', 'giữ 2 dòng trùng';
  assert (select unit from public.tracking_debit_lines where item_name = 'Giày BH08 (đôi)' limit 1) = 'Đôi', 'ĐVT theo danh_muc';
  assert (select supplier_id from public.tracking_debit_lines where ma_ncc = 'ZZ') = (select id from public.suppliers where code = 'T_X'), 'NCC ghép tay';
  assert (select status from public.tracking_imports where id = (pv->>'importId')::bigint) = 'applied', 'trạng thái applied';
  assert not exists (select 1 from public.tracking_stage_debit_lines), 'dọn staging';
  -- ncc_info: chỉ điền trường trống được chọn
  assert (select address from public.suppliers where id = an) = 'Hải Phòng', 'điền địa chỉ';
  assert (select tax_code from public.suppliers where id = an) = '0123', 'điền MST';
  assert (select contact_name from public.suppliers where id = an) = 'Đã nhập tay', 'không ghi đè';
  assert (select contract_no from public.suppliers where id = an) = '', 'không chọn thì không điền';
  -- lũy kế đầu kỳ dựng lại theo đợt lớn nhất (R4)
  assert (select count(*) from public.material_baselines where company_id = tv) = 3, 'baseline TV ' || (select count(*) from public.material_baselines where company_id = tv);
  assert (select row(qty, amount, to_round, as_of, source)::text from public.material_baselines
          where company_id = tv and supplier_code = 'T_AN' and name_key = public.vn_fold('Giày BH08 (đôi)'))
         = row(15::numeric, 150::numeric, 2, '2026-09-02'::date, 'tracking #' || (pv->>'importId'))::text, 'baseline Giày (ngày trống → ngày lớn nhất đợt)';
  assert (select material_id from public.material_baselines where company_id = tv and supplier_code = 'T_AN' and name = 'Giày BH08 (đôi)')
         = (select id from public.materials where code = 'TK-GIAY'), 'baseline khớp vật tư';
  assert (select qty from public.material_baselines where company_id = vd) = 15, 'trùng khoá lấy occurrence lớn nhất';
  insert into t_r values ('i1', pv->'importId');
end $$;

-- 3. nạp lại payload y hệt → không đổi gì
do $$
declare pv jsonb; r jsonb;
begin
  pv := public.tracking_import_stage((select v from t_p where k = 'p1'));
  assert pv->'debitLines' = '{"new":0,"changed":0,"unchanged":6,"removed":0}', 'nạp lại dòng ' || (pv->'debitLines')::text;
  assert pv->'supplyEvents' = '{"new":0,"changed":0,"unchanged":3,"removed":0}', 'nạp lại lần cấp ' || (pv->'supplyEvents')::text;
  assert jsonb_array_length(pv->'unmatchedSuppliers') = 0, 'nhớ bảng ghép NCC';
  r := public.tracking_import_apply((pv->>'importId')::bigint);
  assert (r->>'ok')::boolean, 'áp dụng lại';
end $$;

-- 4. không còn trong file → removed (chỉ công ty có mặt); xuất hiện lại → active
do $$
declare pv jsonb; tv uuid := (select id from public.companies where code = 'TV'); vd uuid := (select id from public.companies where code = 'VD');
begin
  pv := public.tracking_import_stage((select v from t_p where k = 'p2'));
  assert pv->'debitLines' = '{"new":0,"changed":0,"unchanged":3,"removed":1}', 'p2 dòng ' || (pv->'debitLines')::text;
  assert pv->'supplyEvents' = '{"new":0,"changed":0,"unchanged":2,"removed":1}', 'p2 lần cấp ' || (pv->'supplyEvents')::text;
  perform public.tracking_import_apply((pv->>'importId')::bigint);
  assert (select state from public.tracking_debit_lines where item_name = 'Mũ thử N20') = 'removed', 'dòng Mũ removed';
  assert (select state from public.tracking_supply_events where company_id = tv and seq_cum = 2) = 'removed', 'lần cấp 2 removed';
  assert (select bool_and(state = 'active') from public.tracking_debit_lines where company_id = vd), 'VĐ không có file: giữ nguyên';
  assert (select count(*) from public.material_baselines where company_id = tv) = 2, 'baseline bỏ dòng removed';
  assert (select count(*) from public.material_baselines where company_id = vd) = 1, 'baseline VĐ giữ nguyên';

  pv := public.tracking_import_stage((select v from t_p where k = 'p1'));
  assert pv->'debitLines' = '{"new":0,"changed":1,"unchanged":5,"removed":0}', 'xuất hiện lại ' || (pv->'debitLines')::text;
  perform public.tracking_import_apply((pv->>'importId')::bigint);
  assert (select state from public.tracking_debit_lines where item_name = 'Mũ thử N20') = 'active', 'Mũ active lại';
end $$;

-- 5. trùng khoá lần cấp → lỗi chặn
do $$
declare pv jsonb;
begin
  pv := public.tracking_import_stage((select v from t_p where k = 'p3'));
  assert pv->'blockingErrors'->0->>'code' = 'TRACKING_DUPLICATE_EVENT', 'lỗi chặn';
  begin
    perform public.tracking_import_apply((pv->>'importId')::bigint);
    raise exception 'phải lỗi';
  exception when raise_exception then
    assert sqlerrm = 'TRACKING_DUPLICATE_EVENT', sqlerrm;
  end;
  -- 6. huỷ → không áp dụng được nữa
  perform public.tracking_import_discard((pv->>'importId')::bigint);
  begin
    perform public.tracking_import_apply((pv->>'importId')::bigint);
    raise exception 'phải lỗi';
  exception when raise_exception then
    assert sqlerrm = 'TRACKING_STALE', sqlerrm;
  end;
  insert into t_r values ('stage', public.tracking_import_stage((select v from t_p where k = 'p2'))->'importId');
end $$;

-- 7. lỗi giữa chừng → bảng thật không đổi, lần nạp failed
reset role;
update public.tracking_stage_debit_lines set item_name = null where import_id = (select v::bigint from t_r where k = 'stage') and source_row = 2;
create temp table t_before as
  select (select count(*) from public.tracking_debit_lines where state = 'removed') n_removed,
         (select count(*) from public.material_baselines) n_base;
grant all on t_before to authenticated;
select pg_temp.login('00000000-0000-0000-0000-0000000000c1');
do $$
declare r jsonb; i bigint := (select v::bigint from t_r where k = 'stage');
begin
  r := public.tracking_import_apply(i);
  assert not (r->>'ok')::boolean, 'phải báo lỗi ' || r::text;
  assert (select status from public.tracking_imports where id = i) = 'failed', 'failed';
  assert (select count(*) from public.tracking_debit_lines where state = 'removed') = (select n_removed from t_before), 'không đánh dấu removed';
  assert (select count(*) from public.material_baselines) = (select n_base from t_before), 'baseline không đổi';
end $$;

-- 8. quyền đọc: volume.view + phạm vi công ty
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
do $$ begin
  assert (select count(*) from public.tracking_debit_lines) = 4, 'người lập TV chỉ thấy TV';
  assert (select count(*) from public.tracking_supply_events) = 2, 'lần cấp TV';
  assert (select count(*) from public.tracking_imports) = 0, 'không xem lịch sử nạp';
  assert (select count(*) from public.tracking_stage_debit_lines) = 0, 'không đọc staging';
end $$;
select pg_temp.login('00000000-0000-0000-0000-0000000000a2');
do $$ begin
  assert (select count(*) from public.tracking_debit_lines) = 2, 'người lập VĐ chỉ thấy VĐ';
end $$;

-- dọn dữ liệu thử
reset role;
delete from public.tracking_debit_lines; delete from public.tracking_supply_events;
delete from public.tracking_supplier_map; delete from public.tracking_material_map; delete from public.tracking_catalog_aliases;
delete from public.tracking_imports;
delete from public.material_baselines;
delete from public.materials where code in ('TK-GIAY', 'TK-MU');
delete from public.suppliers where code in ('T_AN', 'T_X');
\echo tracking_import OK
