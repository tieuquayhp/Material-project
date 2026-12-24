-- Thêm phiếu nhanh: đúng công ty, trạng thái theo ngày giao, chặn trùng số
reset role;
update public.units set company_id = (select id from public.companies where code = 'TV') where name = 'Công ty Tư vấn';
update public.app_roles set permissions = array_remove(permissions, 'scope.all_companies') where code = 'requester';
update public.profiles set roles = '{requester}', is_active = true, unit_id = (select id from public.units where name = 'Công ty Tư vấn') where id = '00000000-0000-0000-0000-0000000000a1';
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
do $$ declare tv uuid; vd uuid; r uuid; begin
  select id into tv from public.companies where code = 'TV';
  select id into vd from public.companies where code = 'VD';
  r := public.quick_add_request(tv, '901/TV', 901, '', date '2026-12-01', null, 'Thép D10; xi măng', null, date '2026-12-05');
  assert (select status from public.requests where id = r) = 'delivered', 'có ngày giao thì Đã giao đủ';
  assert (select count(*) from public.request_lines where request_id = r and free_text) = 1, 'một dòng vật tư chữ tự do';
  r := public.quick_add_request(tv, '902/TV', 902, '', date '2026-12-02', null, '', null, null);
  assert (select status from public.requests where id = r) = 'approved', 'chưa ngày giao thì Đã duyệt';
  begin perform public.quick_add_request(tv, '901/TV', 901, '', date '2026-12-01', null, 'x', null, null); assert false, 'phải chặn trùng số';
  exception when unique_violation then null; end;
  begin perform public.quick_add_request(vd, '903/BĐVĐ', 903, '', date '2026-12-01', null, 'x', null, null); assert false, 'không thêm cho công ty khác';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
select 'quick_add OK';
