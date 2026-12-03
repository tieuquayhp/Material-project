-- Vào số + ngày sau khi duyệt xong (quyền requests.number) + xoá phiếu (chỉ Quản trị)
select pg_temp.login('00000000-0000-0000-0000-0000000000c1');
create temp table t_m as
select (public.save_request(null, jsonb_build_object(
  'request', jsonb_build_object('form_type','other','company_id',(select id from public.companies where code='TV'),'request_date','2026-11-05','requester_name','Admin'),
  'lines', jsonb_build_array(jsonb_build_object('name','Vật tư thử','unit','Cái','qty_requested',3))
))).id;
create temp table t_auto as
select (public.save_request(null, jsonb_build_object(
  'request', jsonb_build_object('form_type','other','company_id',(select id from public.companies where code='TV'),'request_date','2026-11-05','requester_name','Admin'),
  'lines', jsonb_build_array(jsonb_build_object('name','Vật tư thử 2','unit','Cái','qty_requested',1))
))).id;
reset role;
grant select on t_m, t_auto to authenticated;
do $$ begin
  assert (select request_no from public.requests where id = (select id from t_m)) is null, 'phiếu mới chưa có số';
  assert exists (select 1 from public.app_permissions where code = 'requests.number'), 'thiếu quyền requests.number';
end $$;

-- nháp: chưa vào số được
select pg_temp.login('00000000-0000-0000-0000-0000000000c1');
do $$ begin
  begin perform public.set_request_number((select id from t_m), '50', '2026-11-20'); assert false, 'nháp không được vào số';
  exception when raise_exception then if sqlerrm <> 'NOT_APPROVED' then raise; end if; end;
end $$;
reset role;
update public.requests set status = 'approved' where id in (select id from t_m union select id from t_auto);

-- người lập không có quyền vào số
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
do $$ begin
  begin perform public.set_request_number((select id from t_m), '50', '2026-11-20'); assert false, 'người lập không được vào số';
  exception when insufficient_privilege then null; end;
  assert (select count(*) from public.requests_awaiting_number()) = 0, 'người lập không thấy danh sách chờ vào số';
end $$;
-- Quản trị (mọi quyền): vào số + ngày
select pg_temp.login('00000000-0000-0000-0000-0000000000c1');
do $$ begin
  assert (select count(*) from public.requests_awaiting_number() where id in (select id from t_m union select id from t_auto)) = 2, 'danh sách chờ vào số';
  perform public.set_request_number((select id from t_m), ' 50a ', '2026-11-20');
  assert (select request_no from public.requests where id = (select id from t_m)) = '50A/TV', 'vào số: ' || (select request_no from public.requests where id = (select id from t_m));
  assert (select request_date from public.requests where id = (select id from t_m)) = '2026-11-20', 'ngày chính thức';
  assert (select request_no_seq from public.requests where id = (select id from t_m)) = 50, 'seq';
  -- trùng số trong cùng công ty
  begin perform public.set_request_number((select id from t_auto), '50A', '2026-11-20'); assert false, 'phải chặn số trùng';
  exception when unique_violation then null; end;
  -- số sai định dạng / thiếu ngày
  begin perform public.set_request_number((select id from t_auto), 'abc', '2026-11-20'); assert false, 'phải chặn số sai';
  exception when raise_exception then if sqlerrm <> 'INVALID_REQUEST_NO' then raise; end if; end;
  begin perform public.set_request_number((select id from t_auto), '51', null); assert false, 'phải chặn thiếu ngày';
  exception when raise_exception then if sqlerrm <> 'VALIDATION' then raise; end if; end;
  -- sửa lại số đã vào
  perform public.set_request_number((select id from t_m), '51', '2026-11-21');
  assert (select request_no from public.requests where id = (select id from t_m)) = '51/TV', 'sửa số';
  assert (select count(*) from public.requests_awaiting_number() where id = (select id from t_m)) = 0, 'đã vào số thì rời danh sách chờ';
end $$;
reset role;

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
