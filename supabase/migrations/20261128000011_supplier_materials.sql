-- Danh mục vật tư theo nhà cung cấp: một vật tư có thể do nhiều NCC cấp, mỗi NCC có giá và ghi chú riêng.

alter table public.materials add column if not exists aliases text[] not null default '{}';
alter table public.materials add column if not exists note text;
-- tên vật tư không trùng (không phân biệt hoa thường, khoảng trắng thừa) để nhập lại không bị nhân đôi
create unique index if not exists materials_name_key
  on public.materials (lower(regexp_replace(btrim(name), '\s+', ' ', 'g')));

create table if not exists public.supplier_materials (
  id uuid primary key default gen_random_uuid(),
  supplier_id uuid not null references public.suppliers(id) on delete cascade,
  material_id uuid not null references public.materials(id) on delete cascade,
  unit_price numeric check (unit_price is null or unit_price >= 0), -- đơn giá chưa VAT
  vat_rate numeric check (vat_rate is null or (vat_rate >= 0 and vat_rate < 100)), -- phần trăm
  note text,
  created_at timestamptz not null default now(),
  unique (supplier_id, material_id)
);
create index if not exists supplier_materials_material on public.supplier_materials (material_id);

alter table public.supplier_materials enable row level security;
drop policy if exists supplier_materials_read on public.supplier_materials;
create policy supplier_materials_read on public.supplier_materials for select to authenticated using (true);
drop policy if exists supplier_materials_admin on public.supplier_materials;
create policy supplier_materials_admin on public.supplier_materials for all to authenticated
  using (public.has_role('admin')) with check (public.has_role('admin'));
