-- Cập nhật đợt 11 (2026-11-28): danh sách người nhận hàng, địa điểm giao hàng cho phiếu đề nghị. Dán vào Supabase SQL Editor và bấm Run. Chạy lại nhiều lần vẫn an toàn.

-- Danh sách người nhận hàng và địa điểm giao hàng do quản trị cấu hình, chọn khi lập phiếu đề nghị.
-- company_id rỗng: dùng cho mọi công ty; có công ty: chỉ hiện cho phiếu của công ty đó.

do $$ begin
  create type public.delivery_option_kind as enum ('receiver', 'place');
exception when duplicate_object then null; end $$;

create table if not exists public.delivery_options (
  id uuid primary key default gen_random_uuid(),
  kind public.delivery_option_kind not null,
  value text not null check (btrim(value) <> ''),
  company_id uuid references public.companies(id) on delete cascade,
  -- mặc định: tự chọn sẵn khi lập phiếu mới
  is_default boolean not null default false,
  is_active boolean not null default true,
  sort_order int not null default 0,
  created_at timestamptz not null default now()
);
create unique index if not exists delivery_options_uniq
  on public.delivery_options (kind, coalesce(company_id, '00000000-0000-0000-0000-000000000000'::uuid), lower(btrim(value)));

alter table public.delivery_options enable row level security;
drop policy if exists delivery_options_read on public.delivery_options;
create policy delivery_options_read on public.delivery_options for select to authenticated using (true);
drop policy if exists delivery_options_admin on public.delivery_options;
create policy delivery_options_admin on public.delivery_options for all to authenticated
  using (public.has_role('admin')) with check (public.has_role('admin'));

-- giá trị ban đầu lấy theo mặc định đang dùng khi in đơn đặt hàng; quản trị sửa lại trong Quản trị > Danh mục
insert into public.delivery_options (kind, value, is_default)
select 'place', 'Ấp Thạnh Đức, xã Đại Ngãi, thành phố Cần Thơ', true
where not exists (select 1 from public.delivery_options where kind = 'place');
insert into public.delivery_options (kind, value, is_default)
select 'receiver', 'Trương Minh Thưởng - 0859000544', true
where not exists (select 1 from public.delivery_options where kind = 'receiver');
