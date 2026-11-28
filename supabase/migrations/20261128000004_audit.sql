-- Nhật ký thay đổi bất biến (constitution II, FR-009)

create table public.audit_log (
  id bigint generated always as identity primary key,
  table_name text not null,
  row_id uuid not null,
  request_id uuid,
  action text not null check (action in ('insert','update','status_change','cancel','delete')),
  actor_id uuid default auth.uid(),
  at timestamptz not null default now(),
  old jsonb,
  new jsonb
);
create index audit_request on public.audit_log (request_id, at);

create or replace function public.audit_row() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  act text := lower(tg_op);
  rid uuid;
  o jsonb := case when tg_op <> 'INSERT' then to_jsonb(old) end;
  n jsonb := case when tg_op <> 'DELETE' then to_jsonb(new) end;
begin
  if tg_op = 'UPDATE' then
    if o = n then return new; end if;
    if tg_table_name = 'requests' and o->>'status' is distinct from n->>'status' then
      act := case when n->>'status' = 'cancelled' then 'cancel' else 'status_change' end;
    end if;
  end if;
  rid := case when tg_table_name = 'requests' then coalesce(n, o)->>'id' else coalesce(n, o)->>'request_id' end;
  insert into audit_log (table_name, row_id, request_id, action, old, new)
  values (tg_table_name, (coalesce(n, o)->>'id')::uuid, rid, act, o, n);
  return coalesce(new, old);
end $$;

create trigger requests_audit after insert or update or delete on public.requests
  for each row execute function public.audit_row();
create trigger request_lines_audit after insert or update or delete on public.request_lines
  for each row execute function public.audit_row();

alter table public.audit_log enable row level security;
-- chỉ đọc, theo quyền xem phiếu; không có policy insert/update/delete cho người dùng
create policy audit_read on public.audit_log for select to authenticated
  using (request_id is null and public.has_role('admin')
         or exists (select 1 from public.requests r where r.id = audit_log.request_id));
