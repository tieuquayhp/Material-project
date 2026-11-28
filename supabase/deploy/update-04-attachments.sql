-- Cập nhật đợt 4 (2026-11-28): hồ sơ đính kèm. Dán vào Supabase SQL Editor và bấm Run. Chạy lại nhiều lần vẫn an toàn.

-- Hồ sơ đính kèm 5 ngăn (FR-010, FR-011, US4). File lưu ở Storage bucket "attachments", đường dẫn {request_id}/{uuid}-{tên file}.
-- File cũ từ Lark chỉ lưu mã file (lark_token) để mở bằng phiên Lark của người xem.

do $$ begin
  create type public.attachment_slot as enum ('pdn', 'delivery_note', 'supplier_payment_request', 'payment_file', 'debit_file');
exception when duplicate_object then null; end $$;

create table if not exists public.attachments (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.requests(id) on delete cascade,
  slot public.attachment_slot not null default 'pdn',
  file_name text not null,
  mime text not null default '',
  size bigint not null default 0,
  storage_path text unique,
  lark_token text,
  source text not null default 'app' check (source in ('app', 'lark')),
  legacy_key text unique, -- chống nhập trùng file cũ: 'lark:<token>' hoặc 'web:<id>'
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  removed_at timestamptz,
  removed_by uuid,
  check (storage_path is not null or lark_token is not null)
);
create index if not exists attachments_request on public.attachments (request_id, slot) where removed_at is null;

drop trigger if exists attachments_audit on public.attachments;
create trigger attachments_audit after insert or update or delete on public.attachments
  for each row execute function public.audit_row();

alter table public.attachments enable row level security;

-- Xem: ai xem được phiếu thì xem được file
drop policy if exists attachments_select on public.attachments;
create policy attachments_select on public.attachments for select to authenticated
  using (exists (select 1 from public.requests r where r.id = request_id));

-- Thêm: người lập của công ty phiếu, hoặc quản trị; ở mọi trạng thái (phiếu giao hàng, hồ sơ TT đến sau khi duyệt)
drop policy if exists attachments_insert on public.attachments;
create policy attachments_insert on public.attachments for insert to authenticated
  with check (source = 'app' and removed_at is null
              and exists (select 1 from public.requests r where r.id = request_id and public.can_write_company(r.company_id)));

-- Không xoá hẳn: chỉ đánh dấu huỷ (removed_at); không có policy delete
drop policy if exists attachments_update on public.attachments;
create policy attachments_update on public.attachments for update to authenticated
  using (removed_at is null and exists (select 1 from public.requests r where r.id = request_id and public.can_write_company(r.company_id)))
  with check (removed_at is not null and removed_by = auth.uid());

-- Chỉ cho đổi removed_at/removed_by khi cập nhật
create or replace function public.guard_attachment_update() returns trigger
language plpgsql set search_path = public as $$
begin
  if (new.request_id, new.slot, new.file_name, new.storage_path, new.lark_token, new.source, new.created_by)
     is distinct from (old.request_id, old.slot, old.file_name, old.storage_path, old.lark_token, old.source, old.created_by) then
    raise exception 'NOT_ALLOWED' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists attachments_guard on public.attachments;
create trigger attachments_guard before update on public.attachments
  for each row execute function public.guard_attachment_update();

-- Storage: bucket riêng tư, tối đa 20 MB/file
insert into storage.buckets (id, name, public, file_size_limit)
values ('attachments', 'attachments', false, 20971520)
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit;

drop policy if exists attachments_obj_select on storage.objects;
create policy attachments_obj_select on storage.objects for select to authenticated
  using (bucket_id = 'attachments'
         and exists (select 1 from public.requests r where r.id::text = (storage.foldername(name))[1]));

drop policy if exists attachments_obj_insert on storage.objects;
create policy attachments_obj_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'attachments'
              and exists (select 1 from public.requests r where r.id::text = (storage.foldername(name))[1]
                          and public.can_write_company(r.company_id)));

-- Số file phiếu đề nghị còn hiệu lực của mỗi phiếu (lọc "có/chưa có file PĐN", FR-012/013)
create or replace view public.request_pdn_files with (security_invoker = true) as
  select request_id, count(*)::int as n from public.attachments
  where slot = 'pdn' and removed_at is null group by request_id;
grant select on public.request_pdn_files to authenticated;
