-- Số phiếu nhập tay + xoá phiếu (chỉ Quản trị)
select pg_temp.login('00000000-0000-0000-0000-0000000000c1');
create temp table t_m as
select (public.save_request(null, jsonb_build_object(
  'request', jsonb_build_object('form_type','other','company_id',(select id from public.companies where code='TV'),'request_date','2026-11-05','requester_name','Admin','request_no',' 50a '),
  'lines', jsonb_build_array(jsonb_build_object('name','Vật tư thử','unit','Cái','qty_requested',3))
))).id;
do $$ begin
  assert (select request_no from public.requests where id = (select id from t_m)) = '50A/TV', 'số nhập tay: ' || (select request_no from public.requests where id = (select id from t_m));
  assert (select request_no_seq from public.requests where id = (select id from t_m)) = 50, 'seq nhập tay';
  -- trùng số trong cùng công ty
  begin
    perform public.save_request(null, jsonb_build_object(
      'request', jsonb_build_object('form_type','other','company_id',(select id from public.companies where code='TV'),'request_date','2026-11-05','requester_name','Admin','request_no','50A'),
      'lines', jsonb_build_array(jsonb_build_object('name','x','unit','x','qty_requested',1))));
    assert false, 'phải chặn số trùng';
  exception when unique_violation then null; end;
  -- số sai định dạng
  begin
    perform public.save_request(null, jsonb_build_object(
      'request', jsonb_build_object('form_type','other','company_id',(select id from public.companies where code='TV'),'request_date','2026-11-05','requester_name','Admin','request_no','abc'),
      'lines', jsonb_build_array(jsonb_build_object('name','x','unit','x','qty_requested',1))));
    assert false, 'phải chặn số sai định dạng';
  exception when raise_exception then if sqlerrm <> 'INVALID_REQUEST_NO' then raise; end if; end;
  -- sửa số khi còn Nháp
  perform public.save_request((select id from t_m), jsonb_build_object(
    'request', jsonb_build_object('request_date','2026-11-05','request_no','51'),
    'lines', jsonb_build_array(jsonb_build_object('name','Vật tư thử','unit','Cái','qty_requested',3))));
  assert (select request_no from public.requests where id = (select id from t_m)) = '51/TV', 'sửa số';
  -- bỏ trống khi sửa → giữ nguyên
  perform public.save_request((select id from t_m), jsonb_build_object(
    'request', jsonb_build_object('request_date','2026-11-05'),
    'lines', jsonb_build_array(jsonb_build_object('name','Vật tư thử','unit','Cái','qty_requested',3))));
  assert (select request_no from public.requests where id = (select id from t_m)) = '51/TV', 'bỏ trống phải giữ số';
end $$;
-- bỏ trống khi lập mới → tự cấp, lớn hơn số lớn nhất
create temp table t_auto as
select (public.save_request(null, jsonb_build_object(
  'request', jsonb_build_object('form_type','other','company_id',(select id from public.companies where code='TV'),'request_date','2026-11-05','requester_name','Admin'),
  'lines', jsonb_build_array(jsonb_build_object('name','Vật tư thử 2','unit','Cái','qty_requested',1))
))).id;
reset role;
do $$ begin
  assert (select request_no_seq from public.requests where id = (select id from t_auto)) > 51, 'tự cấp phải sau số lớn nhất';
end $$;

-- xoá: người lập không được, Quản trị được; phiếu có đơn đặt hàng thì chặn
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
do $$ begin
  begin perform public.delete_request((select id from t_auto)); assert false, 'người lập không được xoá';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
insert into public.purchase_orders (po_no, company_id, supplier_id, request_id)
select 'PO-XOA-1', company_id, (select id from public.suppliers limit 1), (select id from t_m) from public.requests where id = (select id from t_m);
select pg_temp.login('00000000-0000-0000-0000-0000000000c1');
do $$ begin
  begin perform public.delete_request((select id from t_m)); assert false, 'phiếu có đơn phải bị chặn';
  exception when raise_exception then if sqlerrm <> 'REQUEST_HAS_ORDERS' then raise; end if; end;
  perform public.delete_request((select id from t_auto));
end $$;
reset role;
do $$ begin
  assert not exists (select 1 from public.requests where id = (select id from t_auto)), 'phiếu chưa bị xoá';
  assert not exists (select 1 from public.request_lines where request_id = (select id from t_auto)), 'dòng vật tư chưa bị xoá';
  assert exists (select 1 from public.audit_log where request_id = (select id from t_auto) and action = 'delete'), 'thiếu nhật ký xoá';
end $$;
select 'request_no_delete OK';
