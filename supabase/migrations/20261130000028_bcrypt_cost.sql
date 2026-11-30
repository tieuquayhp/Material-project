-- Bảo mật: nâng độ khó băm mật khẩu bcrypt từ cost 6 (mặc định gen_salt('bf')) lên cost 12.
-- - admin_create_user / admin_set_password: mật khẩu mới băm cost 12.
-- - app_login: đăng nhập đúng mà hash cũ còn cost < 12 thì băm lại ngay (tài khoản cũ tự nâng dần).
-- Không đổi phạm vi quyền; chạy lại nhiều lần vẫn an toàn. Quyền gọi hàm giữ nguyên (create or replace).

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
  values ('00000000-0000-0000-0000-000000000000', uid, 'authenticated', 'authenticated', e, crypt(p_password, gen_salt('bf', 12)), now(),
          '{"provider":"email","providers":["email"]}', jsonb_build_object('full_name', p_full_name), now(), now(), '', '', '', '');
  insert into auth.identities (provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
  values (uid::text, uid, jsonb_build_object('sub', uid::text, 'email', e, 'email_verified', true), 'email', now(), now(), now());

  -- trigger on_auth_user_created đã tạo profile; ghi đơn vị, chức vụ, vai trò
  update profiles set full_name = coalesce(p_full_name, ''), position = coalesce(p_position, ''), unit_id = p_unit,
                      roles = coalesce(nullif(p_roles, '{}'), '{viewer}')
  where id = uid;
  return uid;
end $$;

create or replace function public.admin_set_password(p_user uuid, p_password text) returns void
language plpgsql security definer set search_path = public, auth, extensions as $$
begin
  if not has_perm('admin.users') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if not is_admin() and exists (select 1 from profiles where id = p_user and 'admin' = any(roles)) then
    raise exception 'NOT_ALLOWED' using errcode = '42501', detail = 'Chỉ quản trị mới đổi được mật khẩu tài khoản quản trị';
  end if;
  if length(coalesce(p_password, '')) < 8 then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Mật khẩu cần ít nhất 8 ký tự'; end if;
  update auth.users set encrypted_password = crypt(p_password, gen_salt('bf', 12)), updated_at = now() where id = p_user;
  if not found then raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Không tìm thấy người dùng'; end if;
end $$;

create or replace function public.app_login(p_email text, p_password text)
returns table (id uuid, email text, status text)
language plpgsql security definer set search_path = public, extensions, auth as $$
declare
  e text := lower(trim(coalesce(p_email, '')));
  u auth.users;
  active boolean;
begin
  if e = '' or coalesce(p_password, '') = '' then
    return query select null::uuid, null::text, 'INVALID'::text; return;
  end if;
  delete from auth.login_failures f where f.at < now() - interval '1 day';
  if (select count(*) from auth.login_failures f where f.email = e and f.at > now() - interval '15 minutes') >= 10 then
    return query select null::uuid, null::text, 'LOCKED'::text; return;
  end if;
  select * into u from auth.users x where lower(x.email) = e;
  if u.id is null or u.encrypted_password is null
     or u.encrypted_password <> extensions.crypt(p_password, u.encrypted_password) then
    insert into auth.login_failures (email) values (e);
    return query select null::uuid, null::text, 'INVALID'::text; return;
  end if;
  select p.is_active into active from profiles p where p.id = u.id;
  if (u.banned_until is not null and u.banned_until > now()) or not coalesce(active, false) then
    return query select null::uuid, null::text, 'DISABLED'::text; return;
  end if;
  delete from auth.login_failures f where f.email = e;
  -- mật khẩu cũ băm cost thấp (bcrypt cost 6): băm lại cost 12 ngay lúc đã biết mật khẩu đúng
  if coalesce(substring(u.encrypted_password from '^\$2[aby]\$(\d+)\$')::int, 0) < 12 then
    update auth.users x set encrypted_password = extensions.crypt(p_password, extensions.gen_salt('bf', 12)) where x.id = u.id;
  end if;
  update auth.users x set last_sign_in_at = now() where x.id = u.id;
  return query select u.id, u.email::text, 'OK'::text;
end $$;
