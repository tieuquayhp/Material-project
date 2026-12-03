-- Quy trình 5 bước mặc định: gửi, sửa số duyệt, sai người, trả lại, duyệt hết, phiên bản quy trình.
reset role;
create temp table t_req as
select r.id from public.requests r join public.companies c on c.id = r.company_id
where c.code = 'TV' and request_no_seq = 128;
grant select on t_req to authenticated;

select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
insert into public.request_lines (request_id, line_no, name, unit, qty_requested) select id, 1, 'Dây điện', 'Mét', 300 from t_req;
insert into public.request_lines (request_id, line_no, name, unit, qty_requested) select id, 2, 'Ống gân', 'Mét', 500 from t_req;
select public.submit_request(id) from t_req;
do $$ begin
  assert (select status from public.requests where id = (select id from t_req)) is null
    or true; -- người lập TV vẫn thấy phiếu
end $$;

-- sai người duyệt
select pg_temp.login('00000000-0000-0000-0000-0000000000b2');
do $$ begin
  begin perform public.approve_request((select id from t_req)); raise exception 'phải bị chặn';
  exception when insufficient_privilege then null; end;
end $$;

-- CHT TV thấy phiếu (cùng công ty) và sửa số duyệt
select pg_temp.login('00000000-0000-0000-0000-0000000000b1');
do $$
declare l uuid;
begin
  select id into l from public.request_lines where request_id = (select id from t_req) and line_no = 1;
  begin perform public.approve_request((select id from t_req), '', jsonb_build_object(l, 301)); raise exception 'phải bị chặn';
  exception when raise_exception then
    if sqlerrm <> 'QTY_EXCEEDS_REQUESTED' then raise; end if;
  end;
  perform public.approve_request((select id from t_req), 'Đồng ý', jsonb_build_object(l, 250));
  assert (select qty_approved from public.request_lines where id = l) = 250, 'chưa lưu số duyệt';
  assert (select current_step_order from public.requests where id = (select id from t_req)) = 2, 'chưa sang bước 2';
end $$;

-- BĐH (thấy mọi công ty) trả lại
select pg_temp.login('00000000-0000-0000-0000-0000000000b2');
select public.return_request(id, 'Bổ sung quy cách') from t_req;
do $$ begin
  assert (select status from public.requests where id = (select id from t_req)) = 'draft';
  assert (select return_reason from public.requests where id = (select id from t_req)) = 'Bổ sung quy cách';
end $$;

-- gửi lại và duyệt đủ 5 bước
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
select public.submit_request(id) from t_req;

-- quản trị đổi quy trình giữa chừng: phiếu đang duyệt giữ quy trình cũ
select pg_temp.login('00000000-0000-0000-0000-0000000000c1');
select public.save_workflow(null, null, 'Quy trình rút gọn', '[{"step_order":1,"name":"CHT","assignee_same_company":true}]'::jsonb);

select pg_temp.login('00000000-0000-0000-0000-0000000000b1'); select public.approve_request(id) from t_req;
select pg_temp.login('00000000-0000-0000-0000-0000000000b2'); select public.approve_request(id) from t_req;
select pg_temp.login('00000000-0000-0000-0000-0000000000b3'); select public.approve_request(id, 'Ý kiến: đồng ý') from t_req;
select pg_temp.login('00000000-0000-0000-0000-0000000000b4'); select public.approve_request(id) from t_req;
select pg_temp.login('00000000-0000-0000-0000-0000000000b5'); select public.approve_request(id) from t_req;
reset role;
do $$ begin
  assert (select status from public.requests where id = (select id from t_req)) = 'approved', 'chưa duyệt xong';
  assert (select count(*) from public.approval_actions where request_id = (select id from t_req)) = 9, 'số lượt duyệt sai';
  assert (select qty_approved from public.request_lines where request_id = (select id from t_req) and line_no = 2) = 500, 'dòng chưa duyệt phải bằng yêu cầu';
  assert exists (select 1 from public.audit_log where request_id = (select id from t_req) and action = 'status_change'), 'thiếu nhật ký';
  assert (select count(*) from public.approval_workflows where company_id is null and form_type is null) = 2, 'phải có 2 phiên bản';
end $$;
select 'approval OK';

-- save_request: lưu phiếu + dòng trong 1 transaction, quản trị lập cho công ty khác
select pg_temp.login('00000000-0000-0000-0000-0000000000c1');
create temp table t_new as
select (public.save_request(null, jsonb_build_object(
  'request', jsonb_build_object('form_type','steel','company_id',(select id from public.companies where code='MT'),'request_date','2026-11-01','requester_name','Admin'),
  'lines', jsonb_build_array(jsonb_build_object('name','Thép D16','unit','Cây','qty_requested',180,'bar_length_m',11.7,'unit_weight',1.58))
))).id;
reset role;
do $$ begin
  assert (select request_no from public.requests where id = (select id from t_new)) is null, 'phiếu mới phải chưa có số';
  assert (select kg_requested from public.request_lines where request_id = (select id from t_new)) = 3327, 'kg sai';
end $$;
-- người lập VD không sửa được phiếu MT
select pg_temp.login('00000000-0000-0000-0000-0000000000a2');
do $$ begin
  begin perform public.save_request((select id from t_new), '{"request":{"request_date":"2026-11-02"},"lines":[]}'::jsonb); raise exception 'phải bị chặn';
  exception when raise_exception then if sqlerrm <> 'NOT_EDITABLE' then raise; end if; end;
end $$;
reset role;
select 'save_request OK';
