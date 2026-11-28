-- Cấp số phiếu không trùng (research R4)

create or replace function public.format_request_no(p_company uuid, p_seq int, p_variant text default '')
returns text language sql stable as $$
  select replace(replace(c.number_format, '{n}', p_seq::text || coalesce(p_variant, '')), '{suffix}', c.number_suffix)
  from public.companies c where c.id = p_company
$$;

-- Xem trước số tiếp theo (không giữ số)
create or replace function public.peek_request_no(p_company uuid, p_date date default current_date)
returns table (seq int, request_no text) language sql stable security definer set search_path = public as $$
  select coalesce(max(r.request_no_seq), 0) + 1,
         format_request_no(p_company, coalesce(max(r.request_no_seq), 0) + 1)
  from requests r join companies c on c.id = r.company_id
  where r.company_id = p_company
    and (not c.reset_yearly or extract(year from r.request_date) = extract(year from p_date))
$$;

-- Cấp số khi lưu: khoá dòng bộ đếm nên hai người lưu cùng lúc nhận hai số khác nhau
create or replace function public.next_request_no(p_company uuid, p_date date default current_date)
returns table (seq int, request_no text) language plpgsql security definer set search_path = public as $$
declare
  y int;
  start_no int;
  n int;
begin
  select case when reset_yearly then extract(year from p_date)::int else 0 end into y
  from companies where id = p_company;
  if not found then raise exception 'Công ty không tồn tại' using errcode = 'P0002'; end if;

  -- khởi tạo bộ đếm từ số lớn nhất hiện có (dữ liệu cũ nhập vào)
  select coalesce(max(request_no_seq), 0) into start_no from requests
  where company_id = p_company and (y = 0 or extract(year from request_date) = y);
  insert into request_counters (company_id, year, last_no) values (p_company, y, start_no)
  on conflict (company_id, year) do nothing;

  update request_counters set last_no = greatest(last_no, start_no) + 1
  where company_id = p_company and year = y
  returning last_no into n;
  return query select n, format_request_no(p_company, n);
end $$;

-- Trigger: phiếu mới không có số → tự cấp
create or replace function public.assign_request_no() returns trigger
language plpgsql security definer set search_path = public as $$
declare s int; rn text;
begin
  if new.request_no_seq is null or new.request_no_seq = 0 then
    select seq, request_no into s, rn from next_request_no(new.company_id, new.request_date);
    new.request_no_seq := s;
    new.request_no := rn;
  elsif new.request_no is null or new.request_no = '' then
    new.request_no := format_request_no(new.company_id, new.request_no_seq, new.request_no_variant);
  end if;
  return new;
end $$;

alter table public.requests alter column request_no drop not null;
alter table public.requests alter column request_no_seq drop not null;
alter table public.requests alter column request_no_seq set default 0;
alter table public.requests drop constraint requests_request_no_seq_check;
create trigger requests_assign_no before insert on public.requests
  for each row execute function public.assign_request_no();
alter table public.requests add constraint request_no_present check (request_no is not null and request_no_seq > 0) not valid;
