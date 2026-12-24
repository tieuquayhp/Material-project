-- Thêm phiếu nhanh (như artifact): phiếu đã duyệt/đã giao ghi nhận ngay, không qua luồng duyệt.
-- Người có quyền ghi phiếu của công ty đó (requests.write + can_write_company) dùng được. Chạy lại nhiều lần vẫn an toàn.
create or replace function public.quick_add_request(
  p_company uuid, p_request_no text, p_seq int, p_variant text, p_date date,
  p_work_item uuid, p_materials text, p_expected date, p_delivered date
) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  rid uuid;
begin
  if auth.uid() is null or not public.has_perm('requests.write') or not coalesce(public.can_write_company(p_company), false) then
    raise exception 'NOT_ALLOWED' using errcode = '42501';
  end if;
  insert into public.requests (form_type, company_id, request_no, request_no_seq, request_no_variant, request_date,
    work_item_id, expected_date, delivered_date, note, status, legacy_id)
  values ('other', p_company, p_request_no, p_seq, coalesce(p_variant, ''), p_date, p_work_item, p_expected, p_delivered,
    'Thêm nhanh', case when p_delivered is not null then 'delivered' else 'approved' end::public.request_status,
    'quick:' || gen_random_uuid()::text)
  returning id into rid;
  insert into public.request_lines (request_id, line_no, name, free_text)
  values (rid, 1, coalesce(nullif(btrim(p_materials), ''), '(không ghi vật tư)'), true);
  return rid;
end $$;
revoke all on function public.quick_add_request(uuid, text, int, text, date, uuid, text, date, date) from public, anon;
grant execute on function public.quick_add_request(uuid, text, int, text, date, uuid, text, date, date) to authenticated;
