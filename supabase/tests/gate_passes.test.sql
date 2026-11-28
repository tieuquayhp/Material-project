-- Giấy vào cổng: lập, sửa, nộp CĐT, ghi kết quả, huỷ, phân quyền theo công ty.
reset role;
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
do $$
declare tv uuid; vd uuid; g uuid; g2 uuid;
begin
  select id into tv from public.companies where code = 'TV';
  select id into vd from public.companies where code = 'VD';
  g := public.save_gate_pass(jsonb_build_object(
    'company_id', tv, 'bring_in_from', '2026-10-24', 'bring_in_to', '2026-10-25',
    'items', jsonb_build_array(
      jsonb_build_object('name', 'Gạch Block', 'unit', 'Viên', 'qty', '525', 'remark', 'Cấp BĐTV xe 67C-122.98', 'receiver_company_id', tv, 'plate_no', '67c-122.98'),
      jsonb_build_object('name', 'Gạch Block', 'unit', 'Viên', 'qty', '825', 'remark', 'Cấp BĐVĐ xe 67C-111.40', 'receiver_company_id', vd, 'plate_no', '67C-111.40')),
    'vehicles', jsonb_build_array(
      jsonb_build_object('plate_no', '67c-122.98', 'is_crane', true, 'driver_name', 'Trương Ngọc Hoà', 'driver_id_number', '092078005756'),
      jsonb_build_object('plate_no', '67C-111.40'))));
  assert (select pass_no from public.gate_passes where id = g) = '0001.MAT.BDCC.LP1PP.20261024', 'số theo mẫu LP1PP';
  assert (select plate_no from public.gate_pass_vehicles where pass_id = g and line_no = 1) = '67C-122.98', 'biển số chữ hoa';
  assert (select count(*) from public.gate_pass_vehicles where pass_id = g and is_crane) = 1, '1 xe cẩu';
  assert (select qty from public.gate_pass_items where pass_id = g and line_no = 1) = 525, 'số lượng';
  assert (select receiver_company_id from public.gate_pass_items where pass_id = g and line_no = 2) = vd, 'dòng 2 cấp cho VD';
  assert (select plate_no from public.gate_pass_items where pass_id = g and line_no = 1) = '67C-122.98', 'xe của dòng';

  -- sửa ngày: số giấy đổi theo ngày mang vào, giữ số thứ tự
  perform public.save_gate_pass(jsonb_build_object('id', g, 'bring_in_from', '2026-10-26', 'bring_in_to', '2026-10-26',
    'items', jsonb_build_array(jsonb_build_object('name', 'A'), jsonb_build_object('name', 'B'))));
  assert (select count(*) from public.gate_pass_items where pass_id = g) = 2, 'sau sửa 2 vật tư';
  assert (select count(*) from public.gate_pass_vehicles where pass_id = g) = 0, 'sau sửa 0 xe';
  assert (select pass_no from public.gate_passes where id = g) = '0001.MAT.BDCC.LP1PP.20261026', 'số theo ngày mới';

  begin perform public.save_gate_pass(jsonb_build_object('company_id', tv)); raise exception 'phải lỗi rỗng';
  exception when raise_exception then assert sqlerrm = 'GP_EMPTY', sqlerrm; end;
  begin perform public.save_gate_pass(jsonb_build_object('company_id', tv, 'bring_in_from', '2026-12-05', 'bring_in_to', '2026-12-01',
    'items', jsonb_build_array(jsonb_build_object('name', 'A')))); raise exception 'phải lỗi ngày';
  exception when raise_exception then assert sqlerrm = 'GP_BAD_DATES', sqlerrm; end;
  begin perform public.save_gate_pass(jsonb_build_object('company_id', vd, 'items', jsonb_build_array(jsonb_build_object('name', 'A'))));
    raise exception 'phải chặn công ty khác';
  exception when insufficient_privilege then null; end;

  perform public.submit_gate_pass(g);
  begin perform public.save_gate_pass(jsonb_build_object('id', g, 'items', jsonb_build_array(jsonb_build_object('name', 'A'))));
    raise exception 'phải chặn sửa khi đã nộp';
  exception when raise_exception then assert sqlerrm = 'GP_NOT_EDITABLE', sqlerrm; end;
  begin perform public.record_gate_pass_result(g, false, ' '); raise exception 'phải cần lý do';
  exception when raise_exception then assert sqlerrm = 'VALIDATION', sqlerrm; end;
  perform public.record_gate_pass_result(g, false, 'Thiếu CCCD');
  assert (select status from public.gate_passes where id = g) = 'rejected', 'CĐT không đồng ý';
  perform public.save_gate_pass(jsonb_build_object('id', g, 'bring_in_from', '2026-10-26', 'items', jsonb_build_array(jsonb_build_object('name', 'A'))));
  assert (select status from public.gate_passes where id = g) = 'draft', 'sửa xong về Nháp';
  perform public.submit_gate_pass(g);
  perform public.record_gate_pass_result(g, true, '');
  assert (select status from public.gate_passes where id = g) = 'approved', 'CĐT đồng ý';

  g2 := public.save_gate_pass(jsonb_build_object('company_id', tv, 'bring_in_from', '2026-11-01', 'items', jsonb_build_array(jsonb_build_object('name', 'C'))));
  assert (select pass_no from public.gate_passes where id = g2) = '0002.MAT.BDCC.LP1PP.20261101', 'số thứ hai';
  perform public.cancel_gate_pass(g2);
  assert (select status from public.gate_passes where id = g2) = 'cancelled', 'đã huỷ';
end $$;

-- người lập công ty khác không thấy, không ghi được kết quả giấy của TV
select pg_temp.login('00000000-0000-0000-0000-0000000000a2');
do $$ begin
  assert (select count(*) from public.gate_passes) = 0, 'VD không thấy giấy TV';
end $$;
reset role;
