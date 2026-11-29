-- Cập nhật đợt 18 (2026-11-29): Thông báo trong app — tiêu đề/đường dẫn, tắt từng loại, chống trùng; vượt/ngoài hợp đồng
-- khi nạp tracking, hợp đồng sắp hết hạn, đã nạp tracking.
-- Chạy sau update-17 trong SQL Editor. Chạy lại nhiều lần vẫn an toàn.
-- LƯU Ý: nếu chạy lại update-15 thì phải chạy lại update-16 rồi update-18 (gắn bước vào hàm nạp tracking).

-- Spec 002 / US4: thông báo trong app — tiêu đề, nội dung, đường dẫn, chống trùng; người dùng tự tắt từng loại;
-- người nhận theo quyền + phạm vi công ty; hợp đồng sắp hết hạn; vượt/ngoài hợp đồng khi nạp tracking.
-- Chạy lại nhiều lần vẫn an toàn.

-- ---------- bảng ----------
alter table public.notifications add column if not exists title text not null default '';
alter table public.notifications add column if not exists body text not null default '';
alter table public.notifications add column if not exists link text;
alter table public.notifications add column if not exists ref_table text;
alter table public.notifications add column if not exists ref_id text;
alter table public.notifications add column if not exists dedupe_key text;
create unique index if not exists notifications_dedupe on public.notifications (user_id, dedupe_key) where dedupe_key is not null;
create index if not exists notifications_user_recent on public.notifications (user_id, created_at desc);

create table if not exists public.notification_prefs (
  user_id uuid not null references auth.users(id) on delete cascade,
  kind text not null check (kind in ('pending_approval', 'returned', 'over_contract', 'outside_contract',
                                     'contract_expiring', 'tracking_import')),
  enabled boolean not null default true,
  updated_at timestamptz not null default now(),
  primary key (user_id, kind)
);

-- lần gần nhất mỗi người kiểm tra hợp đồng sắp hết hạn (giới hạn 1 lần/giờ)
create table if not exists public.notification_checks (
  user_id uuid primary key references auth.users(id) on delete cascade,
  expiry_checked_at timestamptz not null default now()
);

alter table public.notification_prefs enable row level security;
alter table public.notification_checks enable row level security;
drop policy if exists notification_prefs_own on public.notification_prefs;
create policy notification_prefs_own on public.notification_prefs for select to authenticated using (user_id = auth.uid());
-- notification_checks: chỉ hàm security definer đọc/ghi

-- ---------- quyền của một người bất kỳ (không phải người đang đăng nhập) ----------
create or replace function public.user_has_perm(u uuid, p text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from profiles pr
    where pr.id = u and pr.is_active
      and ('admin' = any(pr.roles)
           or exists (select 1 from app_roles r where r.code = any(pr.roles) and p = any(r.permissions))))
$$;

-- người u xem được công ty c (c null = không giới hạn công ty)
create or replace function public.user_sees_company(u uuid, c uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select c is null
      or user_has_perm(u, 'scope.all_companies')
      or exists (select 1 from profiles p join units un on un.id = p.unit_id
                 where p.id = u and p.is_active and (un.sees_all_companies or un.company_id = c))
$$;

create or replace function public.notification_enabled(u uuid, k text) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select enabled from notification_prefs where user_id = u and kind = k), true)
$$;

-- Người nhận theo loại (data-model §4). p_company: công ty của dòng; p_contract: hợp đồng (sắp hết hạn).
create or replace function public.notification_recipients(p_kind text, p_company uuid default null,
                                                          p_supplier uuid default null, p_contract uuid default null)
returns setof uuid language sql stable security definer set search_path = public as $$
  select p.id from profiles p
  where p.is_active and notification_enabled(p.id, p_kind)
    and case p_kind
      when 'over_contract' then user_has_perm(p.id, 'volume.view') and user_sees_company(p.id, p_company)
      when 'outside_contract' then user_has_perm(p.id, 'volume.view') and user_sees_company(p.id, p_company)
      when 'contract_expiring' then user_has_perm(p.id, 'contracts.view')
        and (not exists (select 1 from supplier_contract_companies cc where cc.contract_id = p_contract)
             or exists (select 1 from supplier_contract_companies cc
                        where cc.contract_id = p_contract and user_sees_company(p.id, cc.company_id)))
      when 'tracking_import' then user_has_perm(p.id, 'tracking.import')
      else false
    end
$$;

-- Ghi thông báo cho danh sách người nhận; trùng dedupe_key thì bỏ qua. Trả số thông báo mới.
create or replace function public._notify(p_users uuid[], p_kind text, p_title text, p_body text, p_link text,
                                          p_ref_table text default null, p_ref_id text default null,
                                          p_dedupe text default null) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  insert into notifications (user_id, kind, title, body, link, ref_table, ref_id, dedupe_key)
  select distinct u, p_kind, coalesce(p_title, ''), coalesce(p_body, ''), p_link, p_ref_table, p_ref_id, p_dedupe
  from unnest(p_users) u
  where u is not null and notification_enabled(u, p_kind)
  on conflict (user_id, dedupe_key) where dedupe_key is not null do nothing;
  get diagnostics n = row_count;
  return n;
end $$;

-- Thông báo về phiếu (chờ duyệt, bị trả lại) do các hàm cũ ghi chỉ có user_id/request_id/kind:
-- tự điền tiêu đề + đường dẫn, và bỏ qua nếu người nhận đã tắt loại này.
create or replace function public.notifications_fill() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_no text;
begin
  if not notification_enabled(new.user_id, new.kind) then return null; end if;
  if new.request_id is not null and coalesce(new.title, '') = '' then
    select request_no into v_no from requests where id = new.request_id;
    new.title := case new.kind
      when 'pending_approval' then 'Chờ duyệt: phiếu ' || coalesce(v_no, '')
      when 'returned' then 'Phiếu ' || coalesce(v_no, '') || ' bị trả lại'
      else coalesce(v_no, '') end;
    new.link := coalesce(new.link, '/phieu/' || new.request_id);
    new.ref_table := coalesce(new.ref_table, 'requests');
    new.ref_id := coalesce(new.ref_id, new.request_id::text);
  end if;
  return new;
end $$;
drop trigger if exists notifications_fill on public.notifications;
create trigger notifications_fill before insert on public.notifications
  for each row execute function public.notifications_fill();

-- Hợp đồng sắp hết hạn: gọi khi tải trang; chỉ cho người đang đăng nhập, tối đa 1 lần/giờ. Trả số thông báo mới.
create or replace function public.ensure_expiry_notifications() returns int
language plpgsql security definer set search_path = public as $$
declare u uuid := auth.uid(); n int := 0; r record;
begin
  if u is null or not user_has_perm(u, 'contracts.view') then return 0; end if;
  if exists (select 1 from notification_checks where user_id = u and expiry_checked_at > now() - interval '1 hour') then
    return 0;
  end if;
  insert into notification_checks (user_id, expiry_checked_at) values (u, now())
  on conflict (user_id) do update set expiry_checked_at = now();
  for r in
    select c.id, c.contract_no, c.valid_to, c.supplier_name from supplier_contracts_v c
    where c.status = 'expiring' and u in (select notification_recipients('contract_expiring', null, c.supplier_id, c.id))
  loop
    n := n + _notify(array[u], 'contract_expiring', 'Hợp đồng ' || r.contract_no || ' sắp hết hạn',
                     r.supplier_name || ' — hết hạn ngày ' || to_char(r.valid_to, 'DD/MM/YYYY'),
                     '/hop-dong/' || r.id, 'supplier_contracts', r.id::text,
                     'expiring:' || r.id || ':' || r.valid_to);
  end loop;
  return n;
end $$;

-- Sau khi nạp tracking: vượt / ngoài hợp đồng cho các NCC trong lần nạp, và báo đã nạp.
create or replace function public._tracking_notify(p_import bigint) returns int
language plpgsql security definer set search_path = public as $$
declare r record; n int := 0; v_by uuid;
begin
  for r in
    with k as (
      select l.company_id, l.supplier_id, l.material_id, sum(l.qty_period) qty, max(l.round_no) last_round
      from tracking_debit_lines l
      where l.state = 'active' and l.material_id is not null and l.supplier_id is not null
        and l.ma_ncc in (select distinct ma_ncc from tracking_stage_debit_lines where import_id = p_import)
      group by 1, 2, 3
    )
    select k.*, contract_qty(k.supplier_id, k.company_id, k.material_id) cq,
           m.name mat_name, m.unit, s.name sup_name, co.code co_code
    from k join materials m on m.id = k.material_id join suppliers s on s.id = k.supplier_id
    join companies co on co.id = k.company_id
  loop
    if r.cq = -1 then
      n := n + _notify(array(select notification_recipients('outside_contract', r.company_id, r.supplier_id)),
        'outside_contract', 'Ngoài hợp đồng: ' || r.mat_name,
        r.sup_name || ' — ' || r.co_code || ': đã cấp ' || trim_scale(r.qty) || ' ' || r.unit || ', chưa có trong hợp đồng',
        '/khoi-luong/' || r.supplier_id || '/' || r.material_id, 'materials', r.material_id::text,
        'outside:' || r.company_id || ':' || r.supplier_id || ':' || r.material_id);
    elsif r.cq is not null and r.qty > r.cq then
      n := n + _notify(array(select notification_recipients('over_contract', r.company_id, r.supplier_id)),
        'over_contract', 'Vượt khối lượng hợp đồng: ' || r.mat_name,
        r.sup_name || ' — ' || r.co_code || ': lũy kế ' || trim_scale(r.qty) || ' / hợp đồng ' || trim_scale(r.cq) || ' ' || r.unit,
        '/khoi-luong/' || r.supplier_id || '/' || r.material_id, 'materials', r.material_id::text,
        'over:' || r.company_id || ':' || r.supplier_id || ':' || r.material_id || ':' || r.last_round);
    end if;
  end loop;

  select coalesce(applied_by, created_by) into v_by from tracking_imports where id = p_import;
  n := n + _notify(array(select notification_recipients('tracking_import')) || v_by, 'tracking_import',
    'Đã nạp tracking lần #' || p_import, coalesce((select file_name from tracking_imports where id = p_import), ''),
    '/quan-tri/nap-tracking', 'tracking_imports', p_import::text, 'import:' || p_import);
  return n;
end $$;

-- ---------- RPC cho giao diện ----------
create or replace function public.mark_notifications_read(p_ids bigint[] default null) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if auth.uid() is null then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  update notifications set read_at = now()
  where user_id = auth.uid() and read_at is null and (p_ids is null or id = any(p_ids));
  get diagnostics n = row_count;
  return n;
end $$;

create or replace function public.set_notification_pref(p_kind text, p_enabled boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  insert into notification_prefs (user_id, kind, enabled) values (auth.uid(), p_kind, coalesce(p_enabled, true))
  on conflict (user_id, kind) do update set enabled = excluded.enabled, updated_at = now();
end $$;

-- Nối vào tracking_import_apply (sau bước tạo hợp đồng của update-16)
do $$
declare def text; new_def text;
begin
  def := pg_get_functiondef('public.tracking_import_apply(bigint, jsonb)'::regprocedure);
  if position('_tracking_notify' in def) = 0 then
    new_def := replace(def, '    update tracking_imports
    set status = ''applied''',
      '    perform _tracking_notify(p_import);
    update tracking_imports
    set status = ''applied''');
    if new_def = def then raise exception 'không gắn được bước thông báo vào tracking_import_apply'; end if;
    execute new_def;
  end if;
end $$;

revoke execute on function public._notify(uuid[], text, text, text, text, text, text, text),
  public._tracking_notify(bigint), public.notification_recipients(text, uuid, uuid, uuid),
  public.user_has_perm(uuid, text), public.user_sees_company(uuid, uuid), public.notification_enabled(uuid, text)
  from public, anon, authenticated;
revoke execute on function public.ensure_expiry_notifications(), public.mark_notifications_read(bigint[]),
  public.set_notification_pref(text, boolean) from public, anon;
grant execute on function public.ensure_expiry_notifications(), public.mark_notifications_read(bigint[]),
  public.set_notification_pref(text, boolean) to authenticated;
grant select on public.notification_prefs to authenticated;
