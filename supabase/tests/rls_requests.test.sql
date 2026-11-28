-- SC-009: người dùng công ty này không thấy phiếu công ty khác; BĐH thấy tất cả.
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
insert into public.requests (form_type, company_id, request_date, requester_name)
select 'other', id, '2026-10-07', 'Lập TV' from public.companies where code = 'TV';

select pg_temp.login('00000000-0000-0000-0000-0000000000a2');
insert into public.requests (form_type, company_id, request_date, requester_name)
select 'other', id, '2026-10-07', 'Lập VD' from public.companies where code = 'VD';
do $$ begin
  assert (select count(*) from public.requests) = 1, 'VD chỉ được thấy 1 phiếu của mình';
  assert not exists (select 1 from public.requests r join public.companies c on c.id = r.company_id where c.code = 'TV'), 'VD thấy phiếu TV';
end $$;

-- VD không được lập phiếu cho TV
do $$ begin
  begin
    insert into public.requests (form_type, company_id, request_date) select 'other', id, '2026-10-07' from public.companies where code = 'TV';
    raise exception 'phải bị chặn';
  exception when insufficient_privilege then null;
  end;
end $$;

select pg_temp.login('00000000-0000-0000-0000-0000000000b2');
do $$ begin assert (select count(*) from public.requests) = 2, 'BĐH phải thấy cả 2 phiếu'; end $$;

-- Nhật ký không sửa được
do $$ begin
  update public.audit_log set action = 'x';
  assert not found, 'không ai được sửa audit_log';
end $$;
reset role;
select 'rls_requests OK';
