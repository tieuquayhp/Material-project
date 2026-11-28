-- Quy trình duyệt cấu hình được (research R3, FR-007)

create table public.approval_workflows (
  id uuid primary key default gen_random_uuid(),
  company_id uuid references public.companies(id),   -- null = mọi công ty
  form_type public.form_type,                         -- null = mọi loại phiếu
  name text not null,
  version int not null default 1,
  is_active boolean not null default true,            -- chỉ một phiên bản active cho mỗi (company, form_type)
  created_at timestamptz not null default now(),
  created_by uuid references auth.users(id) default auth.uid()
);
create unique index approval_workflows_active
  on public.approval_workflows (company_id, form_type) nulls not distinct
  where is_active;

create table public.approval_steps (
  id uuid primary key default gen_random_uuid(),
  workflow_id uuid not null references public.approval_workflows(id) on delete cascade,
  step_order int not null check (step_order > 0),
  name text not null,
  assignee_user_id uuid references auth.users(id),
  -- vai trò theo đơn vị: unit_id + role 'approver'; null unit = đơn vị của công ty lập phiếu
  assignee_unit_id uuid references public.units(id),
  assignee_same_company boolean not null default false,
  can_edit_approved_qty boolean not null default false,
  comment_only boolean not null default false,
  signature_key text,                                 -- khoá chữ ký trong map Excel
  unique (workflow_id, step_order),
  check (assignee_user_id is not null or assignee_unit_id is not null or assignee_same_company)
);

create table public.approval_actions (
  id bigint generated always as identity primary key,
  request_id uuid not null references public.requests(id) on delete cascade,
  step_order int,
  step_name text,
  actor_id uuid not null default auth.uid() references auth.users(id),
  action text not null check (action in ('submit','approve','return','comment','reassign')),
  comment text not null default '',
  qty_changes jsonb,
  at timestamptz not null default now()
);
create index approval_actions_request on public.approval_actions (request_id, at);

create table public.step_delegations (
  id uuid primary key default gen_random_uuid(),
  from_user uuid not null references auth.users(id),
  to_user uuid not null references auth.users(id),
  valid_from date not null default current_date,
  valid_to date
);

create table public.notifications (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id),
  request_id uuid references public.requests(id) on delete cascade,
  kind text not null,
  read_at timestamptz,
  created_at timestamptz not null default now()
);

alter table public.requests add constraint requests_workflow_fk foreign key (workflow_id) references public.approval_workflows(id);

-- Người dùng u có được duyệt bước s của phiếu thuộc công ty c không?
create or replace function public.user_can_act_step(u uuid, s public.approval_steps, c uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from profiles p left join units un on un.id = p.unit_id
    where p.is_active and 'approver' = any(p.roles)
      and (p.id = u or p.id in (select from_user from step_delegations d
                                where d.to_user = u and current_date between d.valid_from and coalesce(d.valid_to, current_date)))
      and (s.assignee_user_id = p.id
           or (s.assignee_user_id is null and s.assignee_unit_id = p.unit_id)
           or (s.assignee_user_id is null and s.assignee_unit_id is null and s.assignee_same_company and un.company_id = c))
  )
$$;

create or replace function public.is_current_approver(p_request uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from requests r join approval_steps s on s.workflow_id = r.workflow_id and s.step_order = r.current_step_order
    where r.id = p_request and r.status = 'in_review' and user_can_act_step(auth.uid(), s, r.company_id)
  )
$$;

-- Chọn quy trình cụ thể nhất: (công ty + loại) → (công ty) → (loại) → mặc định
create or replace function public.pick_workflow(p_company uuid, p_form public.form_type) returns uuid
language sql stable security definer set search_path = public as $$
  select id from approval_workflows
  where is_active and (company_id = p_company or company_id is null) and (form_type = p_form or form_type is null)
  order by (company_id is not null) desc, (form_type is not null) desc
  limit 1
$$;

create or replace function public.notify_step(p_request uuid) returns void
language sql security definer set search_path = public as $$
  insert into notifications (user_id, request_id, kind)
  select p.id, r.id, 'pending_approval'
  from requests r join approval_steps s on s.workflow_id = r.workflow_id and s.step_order = r.current_step_order
  join profiles p on user_can_act_step(p.id, s, r.company_id)
  where r.id = p_request
$$;

-- Gửi duyệt
create or replace function public.submit_request(p_request uuid) returns public.requests
language plpgsql security definer set search_path = public as $$
declare r requests; wf uuid; first_step int;
begin
  select * into r from requests where id = p_request for update;
  if not found or not (r.company_id = auth_company() and has_role('requester')) then
    raise exception 'NOT_ALLOWED' using errcode = '42501';
  end if;
  if r.status <> 'draft' then raise exception 'NOT_EDITABLE' using errcode = 'P0001'; end if;
  if not exists (select 1 from request_lines where request_id = p_request) then
    raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Phiếu chưa có dòng vật tư';
  end if;
  wf := pick_workflow(r.company_id, r.form_type);
  select min(step_order) into first_step from approval_steps where workflow_id = wf;
  if wf is null or first_step is null then raise exception 'NO_WORKFLOW' using errcode = 'P0001'; end if;

  -- chụp luỹ kế thép kỳ trước tại thời điểm gửi duyệt (research R5)
  if r.form_type = 'steel' then
    update request_lines l set
      prev_pcs = coalesce(c.pcs, 0), prev_kg = coalesce(c.kg, 0)
    from (
      select l2.id, sum(coalesce(o.qty_approved, o.qty_requested)) pcs, sum(coalesce(o.kg_approved, o.kg_requested)) kg
      from request_lines l2
      left join request_lines o on o.material_id = l2.material_id and o.request_id <> l2.request_id
      left join requests orq on orq.id = o.request_id
      where l2.request_id = p_request and l2.material_id is not null
        and (o.id is null or (orq.company_id = r.company_id and orq.work_item_id is not distinct from r.work_item_id
             and orq.form_type = 'steel' and orq.status in ('approved','ordered','delivered') and orq.request_date <= r.request_date))
      group by l2.id
    ) c where c.id = l.id;
  end if;

  update requests set status = 'in_review', workflow_id = wf, current_step_order = first_step, return_reason = null
  where id = p_request returning * into r;
  insert into approval_actions (request_id, step_order, step_name, action) values (p_request, null, null, 'submit');
  perform notify_step(p_request);
  return r;
end $$;

-- Duyệt bước hiện tại; p_qty: {"<line_id>": số duyệt}
create or replace function public.approve_request(p_request uuid, p_comment text default '', p_qty jsonb default null)
returns public.requests
language plpgsql security definer set search_path = public as $$
declare r requests; s approval_steps; nxt int; k text;
begin
  select * into r from requests where id = p_request for update;
  if not found or r.status <> 'in_review' then raise exception 'NOT_EDITABLE' using errcode = 'P0001'; end if;
  select * into s from approval_steps where workflow_id = r.workflow_id and step_order = r.current_step_order;
  if not user_can_act_step(auth.uid(), s, r.company_id) then raise exception 'NOT_ASSIGNEE' using errcode = '42501'; end if;

  if p_qty is not null and p_qty <> '{}'::jsonb then
    if not s.can_edit_approved_qty then raise exception 'NOT_ALLOWED' using errcode = '42501', detail = 'Bước này không được sửa số lượng duyệt'; end if;
    for k in select jsonb_object_keys(p_qty) loop
      update request_lines set qty_approved = (p_qty->>k)::numeric
      where id = k::uuid and request_id = p_request
        and (qty_requested is null or (p_qty->>k)::numeric <= qty_requested);
      if not found then raise exception 'QTY_EXCEEDS_REQUESTED' using errcode = 'P0001'; end if;
    end loop;
  end if;

  insert into approval_actions (request_id, step_order, step_name, action, comment, qty_changes)
  values (p_request, s.step_order, s.name, case when s.comment_only then 'comment' else 'approve' end, coalesce(p_comment, ''), p_qty);

  select min(step_order) into nxt from approval_steps where workflow_id = r.workflow_id and step_order > s.step_order;
  if nxt is null then
    -- bước cuối: dòng chưa có số duyệt lấy bằng số yêu cầu
    update request_lines set qty_approved = qty_requested where request_id = p_request and qty_approved is null;
    update requests set status = 'approved', current_step_order = null where id = p_request returning * into r;
  else
    update requests set current_step_order = nxt where id = p_request returning * into r;
    perform notify_step(p_request);
  end if;
  return r;
end $$;

-- Trả lại: phiếu về Nháp kèm lý do
create or replace function public.return_request(p_request uuid, p_reason text) returns public.requests
language plpgsql security definer set search_path = public as $$
declare r requests; s approval_steps;
begin
  if coalesce(trim(p_reason), '') = '' then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Cần nhập lý do trả lại'; end if;
  select * into r from requests where id = p_request for update;
  if not found or r.status <> 'in_review' then raise exception 'NOT_EDITABLE' using errcode = 'P0001'; end if;
  select * into s from approval_steps where workflow_id = r.workflow_id and step_order = r.current_step_order;
  if not user_can_act_step(auth.uid(), s, r.company_id) then raise exception 'NOT_ASSIGNEE' using errcode = '42501'; end if;
  insert into approval_actions (request_id, step_order, step_name, action, comment) values (p_request, s.step_order, s.name, 'return', p_reason);
  update requests set status = 'draft', current_step_order = null, return_reason = p_reason where id = p_request returning * into r;
  insert into notifications (user_id, request_id, kind) select created_by, id, 'returned' from requests where id = p_request and created_by is not null;
  return r;
end $$;

-- Lưu quy trình mới thành phiên bản mới; phiếu đang duyệt giữ workflow_id cũ
create or replace function public.save_workflow(p_company uuid, p_form public.form_type, p_name text, p_steps jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare old_id uuid; old_ver int; new_id uuid;
begin
  if not has_role('admin') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  select id, version into old_id, old_ver from approval_workflows
  where is_active and company_id is not distinct from p_company and form_type is not distinct from p_form;
  update approval_workflows set is_active = false where id = old_id;
  insert into approval_workflows (company_id, form_type, name, version) values (p_company, p_form, p_name, coalesce(old_ver, 0) + 1)
  returning id into new_id;
  insert into approval_steps (workflow_id, step_order, name, assignee_user_id, assignee_unit_id, assignee_same_company,
                              can_edit_approved_qty, comment_only, signature_key)
  select new_id, (e->>'step_order')::int, e->>'name', nullif(e->>'assignee_user_id','')::uuid, nullif(e->>'assignee_unit_id','')::uuid,
         coalesce((e->>'assignee_same_company')::boolean, false), coalesce((e->>'can_edit_approved_qty')::boolean, false),
         coalesce((e->>'comment_only')::boolean, false), e->>'signature_key'
  from jsonb_array_elements(p_steps) e;
  return new_id;
end $$;

alter table public.approval_workflows enable row level security;
alter table public.approval_steps enable row level security;
alter table public.approval_actions enable row level security;
alter table public.step_delegations enable row level security;
alter table public.notifications enable row level security;
create policy wf_read on public.approval_workflows for select to authenticated using (true);
create policy steps_read on public.approval_steps for select to authenticated using (true);
create policy actions_read on public.approval_actions for select to authenticated
  using (exists (select 1 from public.requests r where r.id = request_id));
create policy deleg_admin on public.step_delegations for all to authenticated using (public.has_role('admin')) with check (public.has_role('admin'));
create policy notif_own on public.notifications for select to authenticated using (user_id = auth.uid());
create policy notif_read on public.notifications for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

revoke execute on function public.save_workflow, public.submit_request, public.approve_request, public.return_request from anon, public;
grant execute on function public.save_workflow, public.submit_request, public.approve_request, public.return_request to authenticated;
