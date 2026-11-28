-- Cập nhật đợt 12 (2026-11-28): Phân quyền theo tính năng và Quản lý người dùng tách riêng. Dán vào Supabase SQL Editor và bấm Run. Chạy lại nhiều lần vẫn an toàn.
-- Người dùng hiện có giữ nguyên quyền: Lập phiếu, Duyệt, Chỉ xem, Quản trị trở thành 4 vai trò mặc định trong Quản trị > Phân quyền.

-- Phân quyền theo tính năng (Phân quyền) và quản lý người dùng tách riêng (Quản lý người dùng).
-- Mỗi vai trò là một danh sách quyền. profiles.roles vẫn chứa mã vai trò nên người dùng cũ giữ nguyên quyền:
--   viewer = Chỉ xem, requester = Lập phiếu, approver = Duyệt, admin = Quản trị (luôn có mọi quyền, không sửa được).
-- Chạy lại nhiều lần vẫn an toàn.

-- ---------- danh mục quyền ----------
create table if not exists public.app_permissions (
  code text primary key,
  feature text not null,
  label text not null,
  sort_order int not null default 0
);

insert into public.app_permissions (code, feature, label, sort_order) values
  ('requests.view',       'Phiếu đề nghị',   'Xem phiếu đề nghị', 10),
  ('requests.write',      'Phiếu đề nghị',   'Lập, sửa, nộp, huỷ phiếu và đính kèm hồ sơ', 11),
  ('requests.approve',    'Phiếu đề nghị',   'Duyệt phiếu (được chọn làm người duyệt, có tab Chờ tôi duyệt)', 12),
  ('po.view',             'Đơn đặt hàng',    'Xem đơn đặt hàng', 20),
  ('po.write',            'Đơn đặt hàng',    'Lập, sửa, nhận hàng, huỷ, xoá đơn', 21),
  ('materials.view',      'Vật tư và NCC',   'Xem vật tư, nhà cung cấp, bảng giá', 30),
  ('materials.write',     'Vật tư và NCC',   'Thêm, sửa, xoá vật tư, nhà cung cấp, bảng giá', 31),
  ('gate.view',           'Giấy vào cổng',   'Xem giấy vào cổng', 40),
  ('gate.write',          'Giấy vào cổng',   'Lập, sửa, nộp, ghi kết quả, huỷ giấy', 41),
  ('scope.all_companies', 'Phạm vi dữ liệu', 'Xem và lập chứng từ cho mọi công ty (không chỉ công ty của mình)', 50),
  ('admin.users',         'Quản trị',        'Quản lý người dùng: tạo, sửa, khoá, đặt lại mật khẩu', 60),
  ('admin.roles',         'Quản trị',        'Phân quyền: tạo và sửa vai trò', 61),
  ('admin.workflows',     'Quản trị',        'Sửa quy trình duyệt', 62),
  ('admin.catalog',       'Quản trị',        'Sửa danh mục chung (công ty, đơn vị, hạng mục)', 63)
on conflict (code) do update set feature = excluded.feature, label = excluded.label, sort_order = excluded.sort_order;

-- ---------- vai trò ----------
create table if not exists public.app_roles (
  code text primary key check (code ~ '^[a-z][a-z0-9_]{1,39}$'),
  name text not null check (btrim(name) <> ''),
  description text not null default '',
  permissions text[] not null default '{}',
  is_system boolean not null default false,
  sort_order int not null default 100,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- 4 vai trò cũ, quyền tương đương cách app đang chạy (chỉ thêm khi chưa có, không ghi đè vai trò đã chỉnh)
insert into public.app_roles (code, name, description, permissions, is_system, sort_order) values
  ('admin', 'Quản trị', 'Toàn quyền, không giới hạn công ty', '{}', true, 1),
  ('requester', 'Lập phiếu', 'Lập phiếu đề nghị, đơn đặt hàng, giấy vào cổng của công ty mình',
   '{requests.view,requests.write,po.view,po.write,materials.view,gate.view,gate.write}', true, 2),
  ('approver', 'Duyệt', 'Duyệt phiếu đề nghị theo quy trình',
   '{requests.view,requests.approve,po.view,materials.view,gate.view}', true, 3),
  ('viewer', 'Chỉ xem', 'Xem mọi mục, không sửa',
   '{requests.view,po.view,materials.view,gate.view}', true, 4)
on conflict (code) do nothing;

-- quyền của vai trò phải có trong danh mục; vai trò Quản trị không sửa quyền được
create or replace function public.app_roles_guard() returns trigger
language plpgsql set search_path = public as $$
declare bad text;
begin
  if tg_op = 'DELETE' then
    if old.is_system then raise exception 'ROLE_SYSTEM' using errcode = 'P0001'; end if;
    if exists (select 1 from profiles where old.code = any(roles)) then raise exception 'ROLE_IN_USE' using errcode = 'P0001'; end if;
    return old;
  end if;
  if tg_op = 'UPDATE' and new.code <> old.code then
    raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Không đổi được mã vai trò';
  end if;
  if new.code = 'admin' then new.permissions := '{}'; end if;
  select x into bad from unnest(new.permissions) x where x not in (select code from app_permissions) limit 1;
  if bad is not null then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Quyền không tồn tại: ' || bad; end if;
  new.permissions := array(select distinct x from unnest(new.permissions) x order by 1);
  if tg_op = 'INSERT' then new.is_system := false; else new.is_system := old.is_system; end if;
  new.updated_at := now();
  return new;
end $$;
drop trigger if exists app_roles_guard on public.app_roles;
create trigger app_roles_guard before insert or update or delete on public.app_roles
  for each row execute function public.app_roles_guard();

-- ---------- hàm kiểm tra quyền ----------
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select 'admin' = any(roles) from profiles where id = auth.uid() and is_active), false)
$$;

create or replace function public.has_perm(p text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from profiles pr
    where pr.id = auth.uid() and pr.is_active
      and ('admin' = any(pr.roles)
           or exists (select 1 from app_roles r where r.code = any(pr.roles) and p = any(r.permissions))))
$$;

-- danh sách quyền của người đang đăng nhập (giao diện dùng để ẩn/hiện menu, nút)
create or replace function public.my_permissions() returns text[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(a.code order by a.sort_order), '{}') from app_permissions a where has_perm(a.code)
$$;

-- giữ tên cũ cho các policy/hàm đang dùng: vai trò cũ quy về quyền tương ứng
create or replace function public.has_role(r text) returns boolean
language sql stable security definer set search_path = public as $$
  select case r
    when 'admin' then is_admin()
    when 'requester' then has_perm('requests.write')
    when 'approver' then has_perm('requests.approve')
    when 'viewer' then exists (select 1 from profiles where id = auth.uid() and is_active)
    else is_admin() or exists (select 1 from profiles where id = auth.uid() and is_active and r = any(roles))
  end
$$;

create or replace function public.auth_sees_all() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select u.sees_all_companies from profiles p join units u on u.id = p.unit_id
                   where p.id = auth.uid() and p.is_active), false)
      or has_perm('scope.all_companies')
$$;

-- quyền ghi chứng từ của công ty c cho tính năng f ('requests' | 'po' | 'gate')
create or replace function public.can_write_company(c uuid, f text) returns boolean
language sql stable security definer set search_path = public as $$
  select has_perm(f || '.write') and (c = auth_company() or has_perm('scope.all_companies'))
$$;
create or replace function public.can_write_company(c uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.can_write_company(c, 'requests')
$$;

-- Các hàm của Đơn đặt hàng / Giấy vào cổng / Quy trình duyệt: đổi kiểm tra quyền sang quyền riêng của tính năng,
-- giữ nguyên phần thân hàm đang chạy trên CSDL (chạy lại không đổi gì thêm).
do $$
declare f record; def text; feat text;
begin
  for f in select p.oid, p.proname from pg_proc p
           where p.pronamespace = 'public'::regnamespace
             and p.proname in ('save_purchase_order', 'receive_purchase_order', 'cancel_purchase_order', 'delete_purchase_order',
                               'reopen_purchase_order', 'save_po_print_info',
                               'save_gate_pass', 'submit_gate_pass', 'record_gate_pass_result', 'cancel_gate_pass', 'delete_gate_pass',
                               'save_workflow')
  loop
    def := pg_get_functiondef(f.oid);
    feat := case when f.proname like '%purchase_order%' or f.proname like '%po_%' then 'po' else 'gate' end;
    def := regexp_replace(def, 'can_write_company\(([^(),]+)\)', 'can_write_company(\1, ''' || feat || ''')', 'g');
    def := replace(def, 'has_role(''admin'')', 'has_perm(''admin.workflows'')');
    execute def;
  end loop;
end $$;

-- ---------- policy theo quyền ----------
do $$
declare t text;
begin
  foreach t in array array['companies', 'units', 'work_items'] loop
    execute format('drop policy if exists %I on public.%I', t || '_admin', t);
    execute format('create policy %I on public.%I for all to authenticated using (public.has_perm(''admin.catalog'')) with check (public.has_perm(''admin.catalog''))', t || '_admin', t);
  end loop;
  foreach t in array array['materials', 'suppliers', 'supplier_materials'] loop
    execute format('drop policy if exists %I on public.%I', t || '_admin', t);
    execute format('create policy %I on public.%I for all to authenticated using (public.has_perm(''materials.write'')) with check (public.has_perm(''materials.write''))', t || '_admin', t);
  end loop;
end $$;

drop policy if exists wf_admin_update on public.approval_workflows;
create policy wf_admin_update on public.approval_workflows for update to authenticated
  using (public.has_perm('admin.workflows')) with check (public.has_perm('admin.workflows'));
drop policy if exists deleg_admin on public.step_delegations;
create policy deleg_admin on public.step_delegations for all to authenticated
  using (public.has_perm('admin.workflows')) with check (public.has_perm('admin.workflows'));

alter table public.app_permissions enable row level security;
alter table public.app_roles enable row level security;
drop policy if exists app_permissions_read on public.app_permissions;
create policy app_permissions_read on public.app_permissions for select to authenticated using (true);
drop policy if exists app_roles_read on public.app_roles;
create policy app_roles_read on public.app_roles for select to authenticated using (true);
drop policy if exists app_roles_write on public.app_roles;
create policy app_roles_write on public.app_roles for all to authenticated
  using (public.has_perm('admin.roles')) with check (public.has_perm('admin.roles'));

-- ---------- người dùng ----------
-- vai trò của người dùng phải là vai trò đã định nghĩa (thay cho ràng buộc 4 vai trò cố định)
alter table public.profiles drop constraint if exists profiles_roles_check;

create or replace function public.profiles_roles_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare bad text;
begin
  new.roles := array(select distinct x from unnest(coalesce(new.roles, '{}')) x order by 1);
  if cardinality(new.roles) = 0 then new.roles := '{viewer}'; end if;
  select x into bad from unnest(new.roles) x where x not in (select code from app_roles) limit 1;
  if bad is not null then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Vai trò không tồn tại: ' || bad; end if;
  -- chỉ Quản trị mới gán/bỏ vai trò Quản trị hoặc sửa tài khoản Quản trị (khi có người đăng nhập)
  if auth.uid() is not null and not is_admin() then
    if 'admin' = any(new.roles) or (tg_op = 'UPDATE' and 'admin' = any(old.roles)) then
      raise exception 'NOT_ALLOWED' using errcode = '42501', detail = 'Chỉ quản trị mới sửa được tài khoản quản trị';
    end if;
  end if;
  return new;
end $$;
drop trigger if exists profiles_roles_guard on public.profiles;
create trigger profiles_roles_guard before insert or update of roles on public.profiles
  for each row execute function public.profiles_roles_guard();

drop policy if exists profiles_admin on public.profiles;
create policy profiles_admin on public.profiles for all to authenticated
  using (public.has_perm('admin.users')) with check (public.has_perm('admin.users'));

drop function if exists public.admin_list_users();
create function public.admin_list_users()
returns table (id uuid, email text, full_name text, "position" text, unit_id uuid, roles text[], is_active boolean,
               last_sign_in_at timestamptz, created_at timestamptz)
language plpgsql stable security definer set search_path = public, auth as $$
begin
  if not has_perm('admin.users') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  return query
    select p.id, u.email::text, p.full_name, p.position, p.unit_id, p.roles, p.is_active, u.last_sign_in_at, p.created_at
    from profiles p join auth.users u on u.id = p.id
    order by p.is_active desc, p.full_name, u.email;
end $$;

create or replace function public.admin_create_user(p_email text, p_password text, p_full_name text, p_position text,
                                                    p_unit uuid, p_roles text[])
returns uuid language plpgsql security definer set search_path = public, auth, extensions as $$
declare uid uuid := gen_random_uuid(); e text := lower(trim(p_email));
begin
  if not has_perm('admin.users') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if e !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Email không hợp lệ'; end if;
  if length(coalesce(p_password, '')) < 8 then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Mật khẩu cần ít nhất 8 ký tự'; end if;
  if exists (select 1 from auth.users where lower(email) = e) then raise exception 'DUPLICATE_EMAIL' using errcode = 'P0001'; end if;
  if 'admin' = any(coalesce(p_roles, '{}')) and not is_admin() then
    raise exception 'NOT_ALLOWED' using errcode = '42501', detail = 'Chỉ quản trị mới gán được vai trò Quản trị';
  end if;

  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, email_change, email_change_token_new, recovery_token)
  values ('00000000-0000-0000-0000-000000000000', uid, 'authenticated', 'authenticated', e, crypt(p_password, gen_salt('bf')), now(),
          '{"provider":"email","providers":["email"]}', jsonb_build_object('full_name', p_full_name), now(), now(), '', '', '', '');
  insert into auth.identities (provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
  values (uid::text, uid, jsonb_build_object('sub', uid::text, 'email', e, 'email_verified', true), 'email', now(), now(), now());

  -- trigger on_auth_user_created đã tạo profile; ghi đơn vị, chức vụ, vai trò
  update profiles set full_name = coalesce(p_full_name, ''), position = coalesce(p_position, ''), unit_id = p_unit,
                      roles = coalesce(nullif(p_roles, '{}'), '{viewer}')
  where id = uid;
  return uid;
end $$;

-- sửa hồ sơ + khoá/mở khoá (khoá thì chặn đăng nhập luôn)
create or replace function public.admin_update_user(p_user uuid, p_full_name text, p_position text, p_unit uuid,
                                                    p_roles text[], p_active boolean)
returns void language plpgsql security definer set search_path = public, auth as $$
begin
  if not has_perm('admin.users') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  update profiles set full_name = coalesce(p_full_name, ''), position = coalesce(p_position, ''), unit_id = p_unit,
                      roles = coalesce(nullif(p_roles, '{}'), '{viewer}'), is_active = coalesce(p_active, true)
  where id = p_user;
  if not found then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Không tìm thấy người dùng'; end if;
  update auth.users set banned_until = case when coalesce(p_active, true) then null else now() + interval '100 years' end,
                        updated_at = now()
  where id = p_user;
end $$;

create or replace function public.admin_set_password(p_user uuid, p_password text) returns void
language plpgsql security definer set search_path = public, auth, extensions as $$
begin
  if not has_perm('admin.users') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if not is_admin() and exists (select 1 from profiles where id = p_user and 'admin' = any(roles)) then
    raise exception 'NOT_ALLOWED' using errcode = '42501', detail = 'Chỉ quản trị mới đổi được mật khẩu tài khoản quản trị';
  end if;
  if length(coalesce(p_password, '')) < 8 then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Mật khẩu cần ít nhất 8 ký tự'; end if;
  update auth.users set encrypted_password = crypt(p_password, gen_salt('bf')), updated_at = now() where id = p_user;
  if not found then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Không tìm thấy người dùng'; end if;
end $$;

-- người dùng đã khoá từ trước cũng bị chặn đăng nhập
update auth.users u set banned_until = now() + interval '100 years'
from public.profiles p where p.id = u.id and not p.is_active and u.banned_until is null;

revoke execute on function public.admin_list_users, public.admin_create_user, public.admin_set_password,
  public.admin_update_user from anon, public;
grant execute on function public.admin_list_users, public.admin_create_user, public.admin_set_password,
  public.admin_update_user, public.has_perm, public.is_admin, public.my_permissions to authenticated;

-- Kiểm tra: phải ra 4 vai trò mặc định và số người của từng vai trò
select r.code, r.name, cardinality(r.permissions) as so_quyen, (select count(*) from public.profiles p where r.code = any(p.roles)) as so_nguoi from public.app_roles r order by r.sort_order;
