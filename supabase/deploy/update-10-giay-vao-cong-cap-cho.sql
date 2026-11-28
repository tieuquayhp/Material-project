-- Cập nhật đợt 10 (2026-11-28): Giấy vào cổng, mỗi dòng vật tư chọn công ty nhận và xe. Dán vào Supabase SQL Editor và bấm Run. Chạy lại nhiều lần vẫn an toàn.

-- Giấy vào cổng: một giấy có nhiều dòng vật tư, mỗi dòng có thể cấp cho một công ty khác nhau và đi trên một xe.
-- Ghi chú in ra theo mẫu "Cấp BĐVĐ xe 67C-122.98" (ứng dụng tự ghép, vẫn sửa tay được).

alter table public.gate_pass_items add column if not exists receiver_company_id uuid references public.companies(id);
alter table public.gate_pass_items add column if not exists plate_no text not null default '';

-- Lưu giấy (thêm mới khi p->>'id' rỗng). Khoá JSON trùng tên cột; thêm items:[{name, register_no, item_type, unit,
-- qty, remark, receiver_company_id, plate_no}], vehicles:[{plate_no, vehicle_type, is_crane, driver_name, driver_id_number, driver_address,
-- driver_phone, driver_company}]. Sửa giấy CĐT không đồng ý thì giấy quay về Nháp.
create or replace function public.save_gate_pass(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := nullif(p->>'id', '')::uuid;
  v_company uuid := nullif(p->>'company_id', '')::uuid;
  v_old gate_passes;
  v_no text := nullif(btrim(p->>'pass_no'), '');
  v_ctr text := coalesce(nullif(btrim(p->>'ctr_code'), ''), 'BDCC');
  v_seq int;
  v_from date := coalesce(nullif(p->>'bring_in_from', '')::date, current_date);
  v_to date := coalesce(nullif(p->>'bring_in_to', '')::date, nullif(p->>'bring_in_from', '')::date, current_date);
  v_req date := coalesce(nullif(p->>'request_date', '')::date, current_date);
  l jsonb;
  i int;
begin
  if v_id is not null then
    select * into v_old from gate_passes where id = v_id for update;
    if not found or not can_write_company(v_old.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
    if v_old.status not in ('draft', 'rejected') then raise exception 'GP_NOT_EDITABLE' using errcode = 'P0001'; end if;
    v_company := coalesce(v_company, v_old.company_id);
  end if;
  if v_company is null or not can_write_company(v_company) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if v_to < v_from then raise exception 'GP_BAD_DATES' using errcode = 'P0001'; end if;
  if jsonb_array_length(coalesce(p->'items', '[]')) = 0 then raise exception 'GP_EMPTY' using errcode = 'P0001'; end if;

  -- số giấy tự tăng theo mẫu 0001.MAT.BDCC.LP1PP.yyyymmdd (ngày mang vào) khi để trống
  perform pg_advisory_xact_lock(hashtext('gate_passes_no'));
  if v_no is null then
    v_seq := v_old.pass_seq;
    if v_seq is null then select coalesce(max(pass_seq), 0) + 1 into v_seq from gate_passes; end if;
    v_no := lpad(v_seq::text, 4, '0') || '.MAT.' || v_ctr || '.LP1PP.' || to_char(v_from, 'YYYYMMDD');
  else
    v_seq := coalesce(nullif(substring(v_no from '^(\d+)\.MAT\.'), '')::int, v_old.pass_seq);
  end if;
  if exists (select 1 from gate_passes where pass_no = v_no and id is distinct from v_id) then
    raise exception 'GP_DUPLICATE_NO' using errcode = 'P0001';
  end if;

  if v_id is null then
    insert into gate_passes (pass_no, pass_seq, company_id) values (v_no, v_seq, v_company) returning id into v_id;
  end if;
  update gate_passes set
    pass_no = v_no, pass_seq = v_seq, ctr_code = v_ctr, company_id = v_company,
    supplier_id = nullif(p->>'supplier_id', '')::uuid,
    request_date = v_req,
    contractor_name = coalesce(btrim(p->>'contractor_name'), ''),
    package_name = coalesce(btrim(p->>'package_name'), ''),
    requester_name = coalesce(btrim(p->>'requester_name'), ''),
    requester_position = coalesce(btrim(p->>'requester_position'), ''),
    requester_phone = coalesce(btrim(p->>'requester_phone'), ''),
    transport_means = coalesce(btrim(p->>'transport_means'), ''),
    bring_in_from = v_from, bring_in_to = v_to,
    bring_in_time = coalesce(btrim(p->>'bring_in_time'), ''),
    gate = coalesce(btrim(p->>'gate'), ''),
    visit_purpose = coalesce(btrim(p->>'visit_purpose'), ''),
    visitor_requester_name = coalesce(btrim(p->>'visitor_requester_name'), ''),
    visitor_requester_position = coalesce(btrim(p->>'visitor_requester_position'), ''),
    visitor_requester_company = coalesce(btrim(p->>'visitor_requester_company'), ''),
    visitor_requester_phone = coalesce(btrim(p->>'visitor_requester_phone'), ''),
    note = coalesce(btrim(p->>'note'), ''),
    status = 'draft', decided_at = null, decided_by = null
  where id = v_id;

  -- danh sách vật tư và xe được ghi lại toàn bộ mỗi lần lưu
  delete from gate_pass_items where pass_id = v_id;
  delete from gate_pass_vehicles where pass_id = v_id;
  i := 0;
  for l in select * from jsonb_array_elements(coalesce(p->'items', '[]')) loop
    if nullif(btrim(l->>'name'), '') is null then raise exception 'VALIDATION' using errcode = 'P0001'; end if;
    i := i + 1;
    insert into gate_pass_items (pass_id, line_no, name, register_no, item_type, unit, qty, remark, receiver_company_id, plate_no)
    values (v_id, i, btrim(l->>'name'), coalesce(btrim(l->>'register_no'), ''), coalesce(btrim(l->>'item_type'), ''),
            coalesce(btrim(l->>'unit'), ''), nullif(l->>'qty', '')::numeric, coalesce(btrim(l->>'remark'), ''),
            nullif(l->>'receiver_company_id', '')::uuid, upper(coalesce(btrim(l->>'plate_no'), '')));
  end loop;
  i := 0;
  for l in select * from jsonb_array_elements(coalesce(p->'vehicles', '[]')) loop
    if nullif(btrim(l->>'plate_no'), '') is null then raise exception 'VALIDATION' using errcode = 'P0001'; end if;
    i := i + 1;
    insert into gate_pass_vehicles (pass_id, line_no, plate_no, vehicle_type, is_crane, driver_name, driver_id_number,
                                    driver_address, driver_phone, driver_company)
    values (v_id, i, upper(regexp_replace(btrim(l->>'plate_no'), '\s+', ' ', 'g')), coalesce(btrim(l->>'vehicle_type'), ''),
            coalesce((l->>'is_crane')::boolean, false), coalesce(btrim(l->>'driver_name'), ''),
            coalesce(btrim(l->>'driver_id_number'), ''), coalesce(btrim(l->>'driver_address'), ''),
            coalesce(btrim(l->>'driver_phone'), ''), coalesce(btrim(l->>'driver_company'), ''));
  end loop;
  return v_id;
end $$;

grant execute on function public.save_gate_pass(jsonb) to authenticated;
