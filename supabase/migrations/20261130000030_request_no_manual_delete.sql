-- Số phiếu: người dùng tự nhập (hệ thống chỉ gợi ý); Quản trị được xoá phiếu.

-- save_request: p.request.request_no là tuỳ chọn, dạng "12" hoặc "12A" (số + chữ cái phụ). Bỏ trống → tự cấp (khi lập mới) hoặc giữ nguyên (khi sửa).
create or replace function public.save_request(p_id uuid, p jsonb) returns public.requests
language plpgsql security invoker set search_path = public as $$
declare
  r requests; q jsonb := p->'request';
  v_no text := nullif(btrim(coalesce(q->>'request_no', '')), '');
  v_m text[];
  v_seq int;
  v_var text;
begin
  if v_no is not null then
    v_m := regexp_match(v_no, '^([0-9]{1,6})([A-Za-z]{0,3})$');
    if v_m is null then raise exception 'INVALID_REQUEST_NO' using errcode = 'P0001'; end if;
    v_seq := v_m[1]::int;
    v_var := upper(v_m[2]);
    if v_seq < 1 then raise exception 'INVALID_REQUEST_NO' using errcode = 'P0001'; end if;
  end if;

  if p_id is null then
    insert into requests (form_type, company_id, request_date, round_label, work_item_id, requester_name, requester_position,
                          addressees, delivery_place, receiver_name, debit_company_text, expected_date, note,
                          request_no_seq, request_no_variant)
    values ((q->>'form_type')::form_type, (q->>'company_id')::uuid, (q->>'request_date')::date, coalesce(q->>'round_label', ''),
            nullif(q->>'work_item_id', '')::uuid, coalesce(q->>'requester_name', ''), coalesce(q->>'requester_position', ''),
            coalesce(array(select jsonb_array_elements_text(q->'addressees')), '{}'), coalesce(q->>'delivery_place', ''),
            coalesce(q->>'receiver_name', ''), coalesce(q->>'debit_company_text', ''), nullif(q->>'expected_date', '')::date,
            coalesce(q->>'note', ''), coalesce(v_seq, 0), coalesce(v_var, ''))
    returning * into r;
  else
    update requests set
      request_date = (q->>'request_date')::date, round_label = coalesce(q->>'round_label', ''),
      work_item_id = nullif(q->>'work_item_id', '')::uuid, requester_name = coalesce(q->>'requester_name', ''),
      requester_position = coalesce(q->>'requester_position', ''),
      addressees = coalesce(array(select jsonb_array_elements_text(q->'addressees')), '{}'),
      delivery_place = coalesce(q->>'delivery_place', ''), receiver_name = coalesce(q->>'receiver_name', ''),
      debit_company_text = coalesce(q->>'debit_company_text', ''), expected_date = nullif(q->>'expected_date', '')::date,
      note = coalesce(q->>'note', ''),
      request_no_seq = coalesce(v_seq, request_no_seq),
      request_no_variant = coalesce(v_var, request_no_variant),
      request_no = case when v_seq is null then request_no else format_request_no(company_id, v_seq, v_var) end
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

-- Xoá phiếu (chỉ Quản trị). Phiếu đã có đơn đặt hàng thì không xoá (phải xoá/chuyển đơn trước).
-- Dòng vật tư, bước duyệt, hồ sơ đính kèm xoá theo; nhật ký thay đổi vẫn giữ lại.
create or replace function public.delete_request(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.has_role('admin') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if exists (select 1 from purchase_orders where request_id = p_id) then
    raise exception 'REQUEST_HAS_ORDERS' using errcode = 'P0001';
  end if;
  delete from requests where id = p_id;
  if not found then raise exception 'NOT_FOUND' using errcode = 'P0002'; end if;
end $$;
revoke all on function public.delete_request(uuid) from public, anon;
grant execute on function public.delete_request(uuid) to authenticated;
