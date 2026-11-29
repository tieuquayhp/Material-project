-- Cập nhật đợt 19 (2026-11-29): tự host trên Postgres thường + PostgREST (spec 003) — đăng nhập trong app, lưu file trên NAS.
-- Chỉ dùng cho DB tự host (sau supabase/bootstrap.sql). KHÔNG chạy trên Supabase Cloud. Chạy lại nhiều lần vẫn an toàn.

-- Spec 003 — tự host trên Postgres thường + PostgREST: đăng nhập trong app, lưu file trên đĩa NAS.
-- Cần chạy sau supabase/bootstrap.sql (schema auth/storage). Chạy lại nhiều lần vẫn an toàn.

-- ===== Đăng nhập =====
create table if not exists auth.login_failures (
  id bigserial primary key,
  email text not null,
  at timestamptz not null default now()
);
create index if not exists login_failures_email_at on auth.login_failures (email, at);

-- Trả về tài khoản khi email + mật khẩu đúng; sai thì trả rỗng (không raise để lượt sai được ghi lại).
-- Quá 10 lần sai trong 15 phút: tạm khoá email đó.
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
  update auth.users x set last_sign_in_at = now() where x.id = u.id;
  return query select u.id, u.email::text, 'OK'::text;
end $$;

-- ===== Lưu file =====
-- Ghi siêu dữ liệu file với quyền của người dùng (security invoker) để áp chính sách RLS storage.objects.
create or replace function public.storage_object_put(p_bucket text, p_name text, p_size bigint, p_mime text)
returns uuid
language plpgsql security invoker set search_path = public, storage as $$
declare
  b storage.buckets;
  new_id uuid;
begin
  if auth.uid() is null then raise exception 'NOT_ALLOWED'; end if;
  if p_name is null or p_name = '' or p_name like '/%' or p_name like '%\\%'
     or p_name ~ '(^|/)\.\.?(/|$)' or length(p_name) > 500 then
    raise exception 'INVALID_PATH';
  end if;
  select * into b from storage.buckets where id = p_bucket;
  if b.id is null then raise exception 'BUCKET_NOT_FOUND'; end if;
  if b.file_size_limit is not null and coalesce(p_size, 0) > b.file_size_limit then
    raise exception 'FILE_TOO_LARGE';
  end if;
  if exists (select 1 from storage.objects o where o.bucket_id = p_bucket and o.name = p_name) then
    raise exception 'DUPLICATE';
  end if;
  insert into storage.objects (bucket_id, name, owner, metadata)
  values (p_bucket, p_name, auth.uid(), jsonb_build_object('size', p_size, 'mimetype', p_mime))
  returning storage.objects.id into new_id;
  return new_id;
end $$;

-- Người dùng có được đọc file này không (RLS select trên storage.objects quyết định)
create or replace function public.storage_object_readable(p_bucket text, p_name text)
returns boolean
language sql stable security invoker set search_path = public, storage as $$
  select exists (select 1 from storage.objects o where o.bucket_id = p_bucket and o.name = p_name)
$$;

-- Bỏ siêu dữ liệu khi ghi file lên đĩa thất bại (chỉ chính người vừa tạo, trong 10 phút)
create or replace function public.storage_object_abort(p_bucket text, p_name text)
returns void
language sql security definer set search_path = public, storage as $$
  delete from storage.objects o
  where o.bucket_id = p_bucket and o.name = p_name and o.owner = auth.uid()
    and o.created_at > now() - interval '10 minutes'
$$;

-- ===== Quyền gọi hàm =====
-- Trên Postgres thường, hàm tạo ra mặc định ai cũng gọi được (PUBLIC, kể cả anon). Với các hàm còn quyền
-- mặc định đó: cấp rõ cho authenticated/service_role rồi thu lại từ PUBLIC. Hàm đã cố ý chặn (revoke) giữ nguyên.
do $$
declare f record;
begin
  for f in
    select p.oid::regprocedure as sig
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and (p.proacl is null
           or exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0 and a.privilege_type = 'EXECUTE'))
  loop
    execute format('grant execute on function %s to authenticated, service_role', f.sig);
    execute format('revoke execute on function %s from public', f.sig);
  end loop;
end $$;
revoke execute on all functions in schema public from anon;
revoke execute on function public.app_login(text, text) from authenticated;
grant execute on function public.app_login(text, text) to anon, service_role;
grant usage, select on all sequences in schema public to authenticated, service_role;
grant select, insert, update, delete on all tables in schema public to authenticated, service_role;

-- PostgREST đọc lại cấu trúc sau khi migration chạy
notify pgrst, 'reload schema';
