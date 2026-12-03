-- Quy trình mới: phiếu đề nghị KHÔNG có số khi lập. Duyệt xong, nhân viên có quyền "Vào số phiếu"
-- (vật tư BĐH) mới nhập số + ngày chính thức. Ngày lúc lập chỉ là ngày tạm.

insert into public.app_permissions (code, feature, label, sort_order) values
  ('requests.number', 'Phiếu đề nghị', 'Vào số và ngày chính thức cho phiếu đã duyệt xong (nhân viên vật tư BĐH)', 13)
on conflict (code) do update set feature = excluded.feature, label = excluded.label, sort_order = excluded.sort_order;

-- Vai trò sẵn cho người vào số (Quản trị chỉ việc gán cho người dùng; sửa được ở màn Phân quyền)
insert into public.app_roles (code, name, description, permissions, is_system, sort_order) values
  ('vao_so', 'Vào số phiếu', 'Nhân viên vật tư BĐH: xem mọi công ty, vào số và ngày phiếu đã duyệt xong',
   '{requests.view,requests.number,scope.all_companies,po.view,materials.view}', false, 20)
on conflict (code) do nothing;

-- Không tự cấp số khi lập phiếu mới
create or replace function public.assign_request_no() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.request_no_seq is null or new.request_no_seq = 0 then
    new.request_no_seq := null;
    new.request_no := null;
  elsif new.request_no is null or new.request_no = '' then
    new.request_no := format_request_no(new.company_id, new.request_no_seq, new.request_no_variant);
  end if;
  return new;
end $$;
alter table public.requests alter column request_no_seq set default null;
alter table public.requests drop constraint if exists request_no_present;
alter table public.requests add constraint request_no_present
  check ((request_no is null and request_no_seq is null) or (request_no is not null and request_no_seq > 0)) not valid;

-- save_request: không còn nhận số phiếu (giữ nguyên số nếu phiếu đã được vào số)
create or replace function public.save_request(p_id uuid, p jsonb) returns public.requests
language plpgsql security invoker set search_path = public as $$
declare r requests; q jsonb := p->'request';
begin
  if p_id is null then
    insert into requests (form_type, company_id, request_date, round_label, work_item_id, requester_name, requester_position,
                          addressees, delivery_place, receiver_name, debit_company_text, expected_date, note)
    values ((q->>'form_type')::form_type, (q->>'company_id')::uuid, (q->>'request_date')::date, coalesce(q->>'round_label', ''),
            nullif(q->>'work_item_id', '')::uuid, coalesce(q->>'requester_name', ''), coalesce(q->>'requester_position', ''),
            coalesce(array(select jsonb_array_elements_text(q->'addressees')), '{}'), coalesce(q->>'delivery_place', ''),
            coalesce(q->>'receiver_name', ''), coalesce(q->>'debit_company_text', ''), nullif(q->>'expected_date', '')::date,
            coalesce(q->>'note', ''))
    returning * into r;
  else
    update requests set
      request_date = (q->>'request_date')::date, round_label = coalesce(q->>'round_label', ''),
      work_item_id = nullif(q->>'work_item_id', '')::uuid, requester_name = coalesce(q->>'requester_name', ''),
      requester_position = coalesce(q->>'requester_position', ''),
      addressees = coalesce(array(select jsonb_array_elements_text(q->'addressees')), '{}'),
      delivery_place = coalesce(q->>'delivery_place', ''), receiver_name = coalesce(q->>'receiver_name', ''),
      debit_company_text = coalesce(q->>'debit_company_text', ''), expected_date = nullif(q->>'expected_date', '')::date,
      note = coalesce(q->>'note', '')
    where id = p_id and status = 'draft'
    returning * into r;
    if not found then raise exception 'NOT_EDITABLE' using errcode = 'P0001'; end if;
    delete from request_lines where request_id = p_id;
  end if;

  insert into request_lines (request_id, line_no, material_id, name, unit, qty_requested, spec_text, purpose, needed_date,
                             design_qty_t, bar_length_m, unit_weight, stock_pcs, stock_kg)
  select r.id, ord::int, nullif(l->>'material_id', '')::uuid, l->>'name', coalesce(l->>'unit', ''), (l->>'qty_requested')::numeric,
         coalesce(l->>'spec_text', ''), coalesce(l->>'purpose', ''), nullif(l->>'needed_date', '')::date,
         nullif(l->>'design_qty_t', '')::numeric, nullif(l->>'bar_length_m', '')::numeric, nullif(l->>'unit_weight', '')::numeric,
         nullif(l->>'stock_pcs', '')::numeric, nullif(l->>'stock_kg', '')::numeric
  from jsonb_array_elements(p->'lines') with ordinality as t(l, ord);
  return r;
end $$;

-- Vào số + ngày chính thức: chỉ người có quyền requests.number, chỉ khi phiếu đã duyệt xong (chưa huỷ).
-- Được vào lại để sửa nhầm. Số dạng "12" hoặc "12A"; trùng số trong công ty → lỗi 23505.
create or replace function public.set_request_number(p_id uuid, p_no text, p_date date) returns public.requests
language plpgsql security definer set search_path = public as $$
declare
  r requests;
  v_no text := nullif(btrim(coalesce(p_no, '')), '');
  v_m text[];
  v_seq int;
  v_var text;
begin
  if not has_perm('requests.number') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if v_no is null then raise exception 'INVALID_REQUEST_NO' using errcode = 'P0001'; end if;
  v_m := regexp_match(v_no, '^([0-9]{1,6})([A-Za-z]{0,3})$');
  if v_m is null or v_m[1]::int < 1 then raise exception 'INVALID_REQUEST_NO' using errcode = 'P0001'; end if;
  if p_date is null then raise exception 'VALIDATION' using errcode = 'P0001'; end if;
  v_seq := v_m[1]::int;
  v_var := upper(v_m[2]);

  select * into r from requests where id = p_id;
  if not found then raise exception 'NOT_FOUND' using errcode = 'P0002'; end if;
  if r.status not in ('approved', 'ordered', 'delivered') then raise exception 'NOT_APPROVED' using errcode = 'P0001'; end if;

  update requests set
    request_no_seq = v_seq, request_no_variant = v_var,
    request_no = format_request_no(company_id, v_seq, v_var),
    request_date = p_date, updated_by = auth.uid()
  where id = p_id
  returning * into r;
  return r;
end $$;
revoke all on function public.set_request_number(uuid, text, date) from public, anon;
grant execute on function public.set_request_number(uuid, text, date) to authenticated;

-- Danh sách phiếu đã duyệt xong nhưng chưa có số (cho người vào số)
create or replace function public.requests_awaiting_number() returns setof public.requests
language sql stable security definer set search_path = public as $$
  select r.* from requests r
  where has_perm('requests.number') and r.request_no is null and r.status in ('approved', 'ordered', 'delivered')
  order by r.created_at
$$;
grant execute on function public.requests_awaiting_number() to authenticated;
