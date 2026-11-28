-- Cập nhật đợt 2 (2026-11-28): dán vào Supabase SQL Editor và bấm Run. Chạy lại nhiều lần vẫn an toàn.

-- Lưu phiếu + dòng vật tư trong một transaction; quản trị được lập phiếu cho mọi công ty.

-- Quyền lập/sửa phiếu của công ty c
create or replace function public.can_write_company(c uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select (has_role('requester') and c = auth_company()) or has_role('admin')
$$;

drop policy if exists requests_insert on public.requests;
create policy requests_insert on public.requests for insert to authenticated
  with check (public.can_write_company(company_id) and status = 'draft');

drop policy if exists requests_update on public.requests;
create policy requests_update on public.requests for update to authenticated
  using (status = 'draft' and public.can_write_company(company_id))
  with check (status in ('draft', 'cancelled') and public.can_write_company(company_id));

drop policy if exists lines_write on public.request_lines;
create policy lines_write on public.request_lines for all to authenticated
  using (exists (select 1 from public.requests r where r.id = request_id and r.status = 'draft' and public.can_write_company(r.company_id)))
  with check (exists (select 1 from public.requests r where r.id = request_id and r.status = 'draft' and public.can_write_company(r.company_id)));

-- p: { request: {...cột requests}, lines: [{...cột request_lines}] } — chạy với quyền người gọi (RLS áp dụng)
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

create or replace function public.cancel_request(p_id uuid, p_reason text) returns public.requests
language plpgsql security invoker set search_path = public as $$
declare r requests;
begin
  update requests set status = 'cancelled', cancelled_at = now(), cancelled_by = auth.uid(),
    note = trim(both from note || E'\nLý do huỷ: ' || coalesce(p_reason, ''))
  where id = p_id and status = 'draft' returning * into r;
  if not found then raise exception 'NOT_EDITABLE' using errcode = 'P0001'; end if;
  return r;
end $$;

-- submit_request: cho phép quản trị gửi duyệt phiếu của mọi công ty
create or replace function public.submit_request(p_request uuid) returns public.requests
language plpgsql security definer set search_path = public as $$
declare r requests; wf uuid; first_step int;
begin
  select * into r from requests where id = p_request for update;
  if not found or not can_write_company(r.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if r.status <> 'draft' then raise exception 'NOT_EDITABLE' using errcode = 'P0001'; end if;
  if not exists (select 1 from request_lines where request_id = p_request) then
    raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Phiếu chưa có dòng vật tư';
  end if;
  wf := pick_workflow(r.company_id, r.form_type);
  select min(step_order) into first_step from approval_steps where workflow_id = wf;
  if wf is null or first_step is null then raise exception 'NO_WORKFLOW' using errcode = 'P0001'; end if;

  if r.form_type = 'steel' then
    update request_lines l set prev_pcs = coalesce(c.pcs, 0), prev_kg = coalesce(c.kg, 0)
    from (
      select l2.id, sum(coalesce(o.qty_approved, o.qty_requested)) pcs, sum(coalesce(o.kg_approved, o.kg_requested)) kg
      from request_lines l2
      left join lateral (
        select o.* from request_lines o join requests orq on orq.id = o.request_id
        where o.request_id <> l2.request_id
          and (o.material_id = l2.material_id or (l2.material_id is null and lower(trim(o.name)) = lower(trim(l2.name))))
          and orq.company_id = r.company_id and orq.work_item_id is not distinct from r.work_item_id
          and orq.form_type = 'steel' and orq.status in ('approved','ordered','delivered') and orq.request_date <= r.request_date
      ) o on true
      where l2.request_id = p_request
      group by l2.id
    ) c where c.id = l.id;
  end if;

  update requests set status = 'in_review', workflow_id = wf, current_step_order = first_step, return_reason = null
  where id = p_request returning * into r;
  insert into approval_actions (request_id, step_order, step_name, action) values (p_request, null, null, 'submit');
  perform notify_step(p_request);
  return r;
end $$;

-- Danh sách phiếu đang chờ người gọi duyệt
create or replace function public.my_pending_requests() returns setof public.requests
language sql stable security definer set search_path = public as $$
  select r.* from requests r
  join approval_steps s on s.workflow_id = r.workflow_id and s.step_order = r.current_step_order
  where r.status = 'in_review' and user_can_act_step(auth.uid(), s, r.company_id)
  order by r.request_date
$$;

grant execute on function public.save_request, public.cancel_request, public.submit_request, public.my_pending_requests to authenticated;
