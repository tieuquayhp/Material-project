-- Người dùng & hàm trợ giúp phân quyền (research R2)

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null default '',
  position text not null default '',
  unit_id uuid references public.units(id),
  roles text[] not null default '{viewer}'
    check (roles <@ array['viewer','requester','approver','admin']::text[]),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create or replace function public.auth_unit() returns uuid
language sql stable security definer set search_path = public as $$
  select unit_id from profiles where id = auth.uid() and is_active
$$;

create or replace function public.auth_company() returns uuid
language sql stable security definer set search_path = public as $$
  select u.company_id from profiles p join units u on u.id = p.unit_id where p.id = auth.uid() and p.is_active
$$;

create or replace function public.auth_sees_all() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select u.sees_all_companies or 'admin' = any(p.roles)
                   from profiles p left join units u on u.id = p.unit_id
                   where p.id = auth.uid() and p.is_active), false)
$$;

create or replace function public.has_role(r text) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select r = any(roles) or 'admin' = any(roles) from profiles where id = auth.uid() and is_active), false)
$$;

-- Tạo profile khi có tài khoản mới
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into profiles (id, full_name) values (new.id, coalesce(new.raw_user_meta_data->>'full_name', ''));
  return new;
end $$;

create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

alter table public.profiles enable row level security;
create policy profiles_read on public.profiles for select to authenticated using (true);
create policy profiles_admin on public.profiles for all to authenticated using (public.has_role('admin')) with check (public.has_role('admin'));

-- Danh mục: ai đăng nhập cũng đọc được, chỉ quản trị sửa
do $$
declare t text;
begin
  foreach t in array array['companies','units','work_items','materials','suppliers'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy %I on public.%I for select to authenticated using (true)', t || '_read', t);
    execute format('create policy %I on public.%I for all to authenticated using (public.has_role(''admin'')) with check (public.has_role(''admin''))', t || '_admin', t);
  end loop;
end $$;
