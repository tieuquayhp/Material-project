-- Số phiếu tự cấp theo công ty, tiếp nối số cũ, không trùng.
reset role;
insert into public.requests (form_type, company_id, request_no_seq, request_date, legacy_id)
select 'other', id, 127, '2026-10-08', 'rec-legacy-127' from public.companies where code = 'TV';

select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
insert into public.requests (form_type, company_id, request_date, requester_name)
select 'other', id, '2026-10-10', 'A' from public.companies where code = 'TV';
insert into public.requests (form_type, company_id, request_date, requester_name)
select 'other', id, '2026-10-10', 'B' from public.companies where code = 'TV';
reset role;
do $$ begin
  assert (select array_agg(request_no order by request_no_seq) from public.requests r join public.companies c on c.id = r.company_id
          where c.code = 'TV' and request_no_seq >= 127) = array['127/TV','128/TV','129/TV'], 'số phiếu sai';
  assert (select request_no from public.requests r join public.companies c on c.id = r.company_id where c.code = 'VD' order by request_no_seq limit 1) = '1/BĐVĐ', 'định dạng VD sai';
end $$;
-- trùng số bị chặn
do $$ begin
  begin
    insert into public.requests (form_type, company_id, request_no_seq, request_date) select 'other', id, 128, '2026-10-10' from public.companies where code = 'TV';
    raise exception 'phải bị chặn';
  exception when unique_violation then null;
  end;
end $$;
select 'numbering OK';
