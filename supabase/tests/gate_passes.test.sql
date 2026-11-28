-- Giấy vào cổng: lập, sửa, gửi duyệt, duyệt/trả lại, huỷ, phân quyền theo công ty.
reset role;
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
do $$
declare tv uuid; vd uuid; g uuid; g2 uuid;
begin
  select id into tv from public.companies where code = 'TV';
  select id into vd from public.companies where code = 'VD';
  g := public.save_gate_pass(jsonb_build_object(
    'company_id', tv, 'purpose', 'delivery', 'valid_from', '2026-12-01', 'valid_to', '2026-12-03',
    'content', 'Giao thép', 'people', jsonb_build_array(jsonb_build_object('full_name', 'Nguyễn Văn A', 'id_number', '0123', 'birth_year', '1990')),
    'vehicles', jsonb_build_array(jsonb_build_object('plate_no', '65c 123.45', 'driver_name', 'Nguyễn Văn A'))));
  assert (select pass_no from public.gate_passes where id = g) = 'GVC-0001', 'số tự tăng';
  assert (select plate_no from public.gate_pass_vehicles where pass_id = g) = '65C123.45', 'biển số chuẩn hoá';
  assert (select count(*) from public.gate_pass_people where pass_id = g) = 1, 'có 1 người';

  -- sửa: ghi lại danh sách
  perform public.save_gate_pass(jsonb_build_object('id', g, 'valid_from', '2026-12-01', 'valid_to', '2026-12-05',
    'people', jsonb_build_array(jsonb_build_object('full_name', 'A'), jsonb_build_object('full_name', 'B'))));
  assert (select count(*) from public.gate_pass_people where pass_id = g) = 2, 'sau sửa 2 người';
  assert (select count(*) from public.gate_pass_vehicles where pass_id = g) = 0, 'sau sửa 0 xe';
  assert (select pass_no from public.gate_passes where id = g) = 'GVC-0001', 'giữ số khi sửa';

  begin perform public.save_gate_pass(jsonb_build_object('company_id', tv)); raise exception 'phải lỗi rỗng';
  exception when raise_exception then assert sqlerrm = 'GP_EMPTY', sqlerrm; end;
  begin perform public.save_gate_pass(jsonb_build_object('company_id', tv, 'valid_from', '2026-12-05', 'valid_to', '2026-12-01',
    'people', jsonb_build_array(jsonb_build_object('full_name', 'A')))); raise exception 'phải lỗi ngày';
  exception when raise_exception then assert sqlerrm = 'GP_BAD_DATES', sqlerrm; end;
  begin perform public.save_gate_pass(jsonb_build_object('company_id', vd, 'people', jsonb_build_array(jsonb_build_object('full_name', 'A'))));
    raise exception 'phải chặn công ty khác';
  exception when insufficient_privilege then null; end;

  -- người lập không tự duyệt được
  perform public.submit_gate_pass(g);
  begin perform public.decide_gate_pass(g, true, ''); raise exception 'phải chặn';
  exception when insufficient_privilege then null; end;
  begin perform public.save_gate_pass(jsonb_build_object('id', g, 'people', jsonb_build_array(jsonb_build_object('full_name', 'A'))));
    raise exception 'phải chặn sửa khi chờ duyệt';
  exception when raise_exception then assert sqlerrm = 'GP_NOT_EDITABLE', sqlerrm; end;

  g2 := public.save_gate_pass(jsonb_build_object('company_id', tv, 'people', jsonb_build_array(jsonb_build_object('full_name', 'C'))));
  assert (select pass_no from public.gate_passes where id = g2) = 'GVC-0002', 'số thứ hai';
  perform public.cancel_gate_pass(g2);
  assert (select status from public.gate_passes where id = g2) = 'cancelled', 'đã huỷ';
end $$;

-- người lập công ty khác không thấy giấy của TV
select pg_temp.login('00000000-0000-0000-0000-0000000000a2');
do $$ begin
  assert (select count(*) from public.gate_passes) = 0, 'VD không thấy giấy TV';
end $$;

-- người duyệt: trả lại cần lý do, sau đó người lập sửa và gửi lại, rồi duyệt
select pg_temp.login('00000000-0000-0000-0000-0000000000b2');
do $$
declare g uuid;
begin
  select id into g from public.gate_passes where pass_no = 'GVC-0001';
  assert g is not null, 'người duyệt thấy giấy';
  begin perform public.decide_gate_pass(g, false, ' '); raise exception 'phải cần lý do';
  exception when raise_exception then assert sqlerrm = 'VALIDATION', sqlerrm; end;
  perform public.decide_gate_pass(g, false, 'Thiếu CCCD');
  assert (select status from public.gate_passes where id = g) = 'rejected', 'bị trả lại';
end $$;

select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
do $$
declare g uuid;
begin
  select id into g from public.gate_passes where pass_no = 'GVC-0001';
  perform public.save_gate_pass(jsonb_build_object('id', g, 'people', jsonb_build_array(jsonb_build_object('full_name', 'A', 'id_number', '0999'))));
  assert (select status from public.gate_passes where id = g) = 'draft', 'sửa giấy bị trả lại về Nháp';
  perform public.submit_gate_pass(g);
end $$;

select pg_temp.login('00000000-0000-0000-0000-0000000000b2');
do $$
declare g uuid;
begin
  select id into g from public.gate_passes where pass_no = 'GVC-0001';
  perform public.decide_gate_pass(g, true, '');
  assert (select status from public.gate_passes where id = g) = 'approved', 'đã duyệt';
  assert (select decided_by from public.gate_passes where id = g) = '00000000-0000-0000-0000-0000000000b2', 'người duyệt';
end $$;
reset role;
