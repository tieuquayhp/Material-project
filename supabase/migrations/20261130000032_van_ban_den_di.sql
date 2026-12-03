-- Sổ văn bản đến / đi của Ban điều hành. Mọi người dùng đăng nhập được XEM; chỉ đơn vị
-- "BĐH dự án Long Phú 1 / Bộ phận vật tư" (và Quản trị) được thêm/sửa/xoá.
-- Chạy lại nhiều lần vẫn an toàn.

create or replace function public.can_write_docs() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select 'admin' = any(p.roles) or coalesce(u.name like 'BĐH%', false)
                   from profiles p left join units u on u.id = p.unit_id
                   where p.id = auth.uid() and p.is_active), false)
$$;
create or replace function public.can_read_docs() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid() and is_active)
$$;

create table if not exists public.doc_incoming (
  id uuid primary key default gen_random_uuid(),
  no int not null check (no > 0) unique,
  received_date date not null,
  issuer text not null default '',
  code text not null default '',
  issued_date date,
  content text not null check (btrim(content) <> ''),
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid() references auth.users(id),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id)
);
create table if not exists public.doc_outgoing (
  id uuid primary key default gen_random_uuid(),
  no int not null check (no > 0) unique,
  issued_date date not null,
  code text not null default '',
  content text not null check (btrim(content) <> ''),
  recipients text[] not null default '{}',
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid() references auth.users(id),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id)
);
create index if not exists doc_incoming_date on public.doc_incoming (received_date desc);
create index if not exists doc_outgoing_date on public.doc_outgoing (issued_date desc);

-- file đính kèm: một trong hai khoá ngoại; xoá chỉ đánh dấu deleted_at
create table if not exists public.doc_files (
  id uuid primary key default gen_random_uuid(),
  incoming_id uuid references public.doc_incoming(id) on delete cascade,
  outgoing_id uuid references public.doc_outgoing(id) on delete cascade,
  storage_path text not null unique,
  file_name text not null,
  mime text not null default '',
  size bigint not null default 0,
  uploaded_at timestamptz not null default now(),
  uploaded_by uuid default auth.uid() references auth.users(id),
  deleted_at timestamptz,
  check ((incoming_id is null) <> (outgoing_id is null))
);
create index if not exists doc_files_incoming on public.doc_files (incoming_id) where deleted_at is null;
create index if not exists doc_files_outgoing on public.doc_files (outgoing_id) where deleted_at is null;

-- danh sách gợi ý (đơn vị phát hành / nơi nhận) lưu riêng để không mất khi xoá văn bản
create table if not exists public.doc_options (
  kind text not null check (kind in ('den', 'di')),
  value text not null check (btrim(value) <> ''),
  primary key (kind, value)
);

-- cập nhật updated_at/updated_by
create or replace function public.doc_touch() returns trigger
language plpgsql set search_path = public as $$
begin new.updated_at := now(); new.updated_by := coalesce(auth.uid(), new.updated_by); return new; end $$;
drop trigger if exists doc_incoming_touch on public.doc_incoming;
create trigger doc_incoming_touch before update on public.doc_incoming for each row execute function public.doc_touch();
drop trigger if exists doc_outgoing_touch on public.doc_outgoing;
create trigger doc_outgoing_touch before update on public.doc_outgoing for each row execute function public.doc_touch();
drop trigger if exists doc_incoming_audit on public.doc_incoming;
create trigger doc_incoming_audit after insert or update or delete on public.doc_incoming for each row execute function public.audit_row();
drop trigger if exists doc_outgoing_audit on public.doc_outgoing;
create trigger doc_outgoing_audit after insert or update or delete on public.doc_outgoing for each row execute function public.audit_row();

alter table public.doc_incoming enable row level security;
alter table public.doc_outgoing enable row level security;
alter table public.doc_files enable row level security;
alter table public.doc_options enable row level security;

do $$ declare t text; begin
  foreach t in array array['doc_incoming', 'doc_outgoing', 'doc_options'] loop
    execute format('drop policy if exists %1$s_read on public.%1$s', t);
    execute format('create policy %1$s_read on public.%1$s for select to authenticated using (public.can_read_docs())', t);
    execute format('drop policy if exists %1$s_write on public.%1$s', t);
    execute format('create policy %1$s_write on public.%1$s for all to authenticated using (public.can_write_docs()) with check (public.can_write_docs())', t);
  end loop;
end $$;
drop policy if exists doc_files_read on public.doc_files;
create policy doc_files_read on public.doc_files for select to authenticated using (deleted_at is null and public.can_read_docs());
drop policy if exists doc_files_write on public.doc_files;
create policy doc_files_write on public.doc_files for all to authenticated
  using (public.can_write_docs())
  with check (public.can_write_docs()
              and (storage_path like coalesce(incoming_id, outgoing_id)::text || '/%'));
grant select, insert, update, delete on public.doc_incoming, public.doc_outgoing, public.doc_files, public.doc_options to authenticated;
grant execute on function public.can_write_docs(), public.can_read_docs() to authenticated;

-- kho tệp
insert into storage.buckets (id, name, public, file_size_limit)
values ('doc-files', 'doc-files', false, 20971520)
on conflict (id) do update set public = false;
drop policy if exists doc_files_obj_select on storage.objects;
create policy doc_files_obj_select on storage.objects for select to authenticated
  using (bucket_id = 'doc-files' and public.can_read_docs()
         and ((storage.foldername(name))[1] in (select id::text from public.doc_incoming union all select id::text from public.doc_outgoing)));
drop policy if exists doc_files_obj_insert on storage.objects;
create policy doc_files_obj_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'doc-files' and public.can_write_docs()
              and ((storage.foldername(name))[1] in (select id::text from public.doc_incoming union all select id::text from public.doc_outgoing)));
