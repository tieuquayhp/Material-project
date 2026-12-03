-- Số phiếu: phiếu mới chưa có số; số cũ (legacy) giữ định dạng theo công ty; không trùng.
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
  -- quy trình mới: phiếu lập mới CHƯA có số (BĐH vào số sau khi duyệt xong)
  assert (select count(*) from public.requests where requester_name in ('A','B') and request_no is null and request_no_seq is null) = 2, 'phiếu mới phải chưa có số';
end $$;
-- Gán số cho 2 phiếu thử để các test sau (duyệt, đơn hàng) dùng được số 128/129 như cũ
update public.requests set request_no_seq = 128, request_no = format_request_no(company_id, 128, '') where requester_name = 'A' and request_no is null;
update public.requests set request_no_seq = 129, request_no = format_request_no(company_id, 129, '') where requester_name = 'B' and request_no is null;
insert into public.requests (form_type, company_id, request_no_seq, request_date, legacy_id)
select 'other', id, 1, '2026-10-08', 'rec-legacy-vd-1' from public.companies where code = 'VD';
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
