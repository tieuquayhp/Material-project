-- Cập nhật đợt 3 (2026-11-28): quản trị người dùng. Dán vào Supabase SQL Editor và bấm Run. Chạy lại nhiều lần vẫn an toàn.
-- Cần chạy update-02-request-rpc.sql trước (nếu chưa chạy).

-- Quản trị người dùng trong app (không cần khoá service_role trên Vercel)
-- Các hàm chạy SECURITY DEFINER và tự kiểm tra quyền admin.

create or replace function public.admin_list_users()
returns table (id uuid, email text, full_name text, "position" text, unit_id uuid, roles text[], is_active boolean, last_sign_in_at timestamptz)
language plpgsql stable security definer set search_path = public, auth as $$
begin
  if not has_role('admin') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  return query
    select p.id, u.email::text, p.full_name, p.position, p.unit_id, p.roles, p.is_active, u.last_sign_in_at
    from profiles p join auth.users u on u.id = p.id
    order by p.full_name, u.email;
end $$;

-- Tạo tài khoản đăng nhập bằng email + mật khẩu (đã xác nhận email), kèm hồ sơ
create or replace function public.admin_create_user(p_email text, p_password text, p_full_name text, p_position text,
                                                    p_unit uuid, p_roles text[])
returns uuid language plpgsql security definer set search_path = public, auth, extensions as $$
declare uid uuid := gen_random_uuid(); e text := lower(trim(p_email));
begin
  if not has_role('admin') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if e !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Email không hợp lệ'; end if;
  if length(coalesce(p_password, '')) < 8 then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Mật khẩu cần ít nhất 8 ký tự'; end if;
  if exists (select 1 from auth.users where lower(email) = e) then raise exception 'DUPLICATE_EMAIL' using errcode = 'P0001'; end if;

  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, email_change, email_change_token_new, recovery_token)
  values ('00000000-0000-0000-0000-000000000000', uid, 'authenticated', 'authenticated', e, crypt(p_password, gen_salt('bf')), now(),
          '{"provider":"email","providers":["email"]}', jsonb_build_object('full_name', p_full_name), now(), now(), '', '', '', '');
  insert into auth.identities (provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
  values (uid::text, uid, jsonb_build_object('sub', uid::text, 'email', e, 'email_verified', true), 'email', now(), now(), now());

  -- trigger on_auth_user_created đã tạo profile; cập nhật đơn vị, chức vụ, vai trò
  update profiles set full_name = coalesce(p_full_name, ''), position = coalesce(p_position, ''), unit_id = p_unit,
                      roles = coalesce(nullif(p_roles, '{}'), '{viewer}')
  where id = uid;
  return uid;
end $$;

create or replace function public.admin_set_password(p_user uuid, p_password text) returns void
language plpgsql security definer set search_path = public, auth, extensions as $$
begin
  if not has_role('admin') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if length(coalesce(p_password, '')) < 8 then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Mật khẩu cần ít nhất 8 ký tự'; end if;
  update auth.users set encrypted_password = crypt(p_password, gen_salt('bf')), updated_at = now() where id = p_user;
  if not found then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Không tìm thấy người dùng'; end if;
end $$;

-- Không cho tự bỏ quyền admin của chính mình (tránh khoá hệ thống)
create or replace function public.guard_self_admin() returns trigger
language plpgsql as $$
begin
  if new.id = auth.uid() and 'admin' = any(old.roles) and (not 'admin' = any(new.roles) or not new.is_active) then
    raise exception 'NOT_ALLOWED' using errcode = '42501', detail = 'Không thể tự bỏ quyền quản trị của chính mình';
  end if;
  return new;
end $$;
drop trigger if exists profiles_guard_self_admin on public.profiles;
create trigger profiles_guard_self_admin before update on public.profiles for each row execute function public.guard_self_admin();

revoke execute on function public.admin_list_users, public.admin_create_user, public.admin_set_password from anon, public;
grant execute on function public.admin_list_users, public.admin_create_user, public.admin_set_password to authenticated;

-- Quản trị được tắt quy trình riêng (quy trình mặc định chỉ thay bằng phiên bản mới qua save_workflow)
drop policy if exists wf_admin_update on public.approval_workflows;
create policy wf_admin_update on public.approval_workflows for update to authenticated
  using (public.has_role('admin')) with check (public.has_role('admin'));
