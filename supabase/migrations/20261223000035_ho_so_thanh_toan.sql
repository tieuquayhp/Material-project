-- Hồ sơ thanh toán: mỗi hồ sơ = nhà cung cấp + đợt thanh toán, gồm hai nhóm file PDF
-- (Hồ sơ thanh toán, Hồ sơ báo nợ). Quyền gán được cho vai trò ở màn Phân quyền.
-- payments.view: xem hồ sơ và file; payments.write: thêm/sửa/xoá hồ sơ và file.
-- Chạy lại nhiều lần vẫn an toàn.
insert into public.app_permissions (code, feature, label, sort_order) values
  ('payments.view',  'Hồ sơ thanh toán', 'Xem hồ sơ thanh toán, hồ sơ báo nợ và file PDF', 38),
  ('payments.write', 'Hồ sơ thanh toán', 'Thêm, sửa, xoá hồ sơ thanh toán và file PDF', 39)
on conflict (code) do update set feature = excluded.feature, label = excluded.label, sort_order = excluded.sort_order;

-- Nhân viên vật tư BĐH (vai trò Vào số) được xem và ghi; các vai trò khác do Quản trị gán thêm.
-- Chỉ thêm quyền còn thiếu, giữ nguyên phần đã chỉnh.
update public.app_roles r
set permissions = array(select distinct x from unnest(r.permissions || v.add) x order by 1)
from (values ('vao_so', '{payments.view,payments.write}'::text[])) v(code, add)
where r.code = v.code and not (r.permissions @> v.add);

create or replace function public.can_write_payments() returns boolean
language sql stable security definer set search_path = public as $$
  select public.has_perm('payments.write')
$$;
create or replace function public.can_read_payments() returns boolean
language sql stable security definer set search_path = public as $$
  select public.has_perm('payments.view') or public.has_perm('payments.write')
$$;

create table if not exists public.payment_dossiers (
  id uuid primary key default gen_random_uuid(),
  supplier_id uuid not null references public.suppliers(id),
  dot text not null check (btrim(dot) <> ''),
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid() references auth.users(id),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id)
);
-- một nhà cung cấp chỉ có một hồ sơ cho mỗi đợt (không phân biệt hoa thường, khoảng trắng đầu/cuối)
create unique index if not exists payment_dossiers_supplier_dot
  on public.payment_dossiers (supplier_id, lower(btrim(dot)));

-- file PDF của hồ sơ; kind: payment = Hồ sơ thanh toán, debt = Hồ sơ báo nợ. Xoá chỉ đánh dấu deleted_at
create table if not exists public.payment_dossier_files (
  id uuid primary key default gen_random_uuid(),
  dossier_id uuid not null references public.payment_dossiers(id) on delete cascade,
  kind text not null check (kind in ('payment', 'debt')),
  storage_path text not null unique,
  file_name text not null,
  mime text not null default 'application/pdf',
  size bigint not null default 0,
  uploaded_at timestamptz not null default now(),
  uploaded_by uuid default auth.uid() references auth.users(id),
  deleted_at timestamptz
);
create index if not exists payment_dossier_files_dossier
  on public.payment_dossier_files (dossier_id, kind) where deleted_at is null;

create or replace function public.payment_touch() returns trigger
language plpgsql set search_path = public as $$
begin new.updated_at := now(); new.updated_by := coalesce(auth.uid(), new.updated_by); return new; end $$;
drop trigger if exists payment_dossiers_touch on public.payment_dossiers;
create trigger payment_dossiers_touch before update on public.payment_dossiers
  for each row execute function public.payment_touch();
drop trigger if exists payment_dossiers_audit on public.payment_dossiers;
create trigger payment_dossiers_audit after insert or update or delete on public.payment_dossiers
  for each row execute function public.audit_row();

drop trigger if exists payment_dossier_files_audit on public.payment_dossier_files;
create trigger payment_dossier_files_audit after insert or update or delete on public.payment_dossier_files
  for each row execute function public.audit_row();

alter table public.payment_dossiers enable row level security;
alter table public.payment_dossier_files enable row level security;

drop policy if exists payment_dossiers_read on public.payment_dossiers;
create policy payment_dossiers_read on public.payment_dossiers for select to authenticated
  using (public.can_read_payments());
drop policy if exists payment_dossiers_write on public.payment_dossiers;
create policy payment_dossiers_write on public.payment_dossiers for all to authenticated
  using (public.can_write_payments()) with check (public.can_write_payments());

drop policy if exists payment_dossier_files_read on public.payment_dossier_files;
create policy payment_dossier_files_read on public.payment_dossier_files for select to authenticated
  using (deleted_at is null and public.can_read_payments());
-- người ghi thấy cả file đã đánh dấu xoá (cần để cập nhật deleted_at); giao diện luôn lọc deleted_at is null
drop policy if exists payment_dossier_files_insert on public.payment_dossier_files;
drop policy if exists payment_dossier_files_update on public.payment_dossier_files;
drop policy if exists payment_dossier_files_write on public.payment_dossier_files;
create policy payment_dossier_files_write on public.payment_dossier_files for all to authenticated
  using (public.can_write_payments())
  with check (public.can_write_payments() and storage_path like dossier_id::text || '/%');

grant select, insert, update, delete on public.payment_dossiers, public.payment_dossier_files to authenticated;
grant execute on function public.can_write_payments(), public.can_read_payments() to authenticated;

-- kho file: riêng tư, tối đa 20 MB mỗi file; đường dẫn {dossier_id}/{ngẫu nhiên}-{tên}.pdf
insert into storage.buckets (id, name, public, file_size_limit)
values ('payment-files', 'payment-files', false, 20971520)
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit;
drop policy if exists payment_files_obj_select on storage.objects;
create policy payment_files_obj_select on storage.objects for select to authenticated
  using (bucket_id = 'payment-files' and public.can_read_payments()
         and (storage.foldername(name))[1] in (select id::text from public.payment_dossiers));
drop policy if exists payment_files_obj_insert on storage.objects;
create policy payment_files_obj_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'payment-files' and public.can_write_payments()
              and (storage.foldername(name))[1] in (select id::text from public.payment_dossiers));
