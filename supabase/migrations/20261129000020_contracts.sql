-- Spec 002 — phần nền: quyền mới (hợp đồng NCC, nạp tracking, khối lượng) và bảng cài đặt chung.
-- Bảng hợp đồng được thêm ở US2. Chạy lại nhiều lần vẫn an toàn.

insert into public.app_permissions (code, feature, label, sort_order) values
  ('contracts.view',  'Hợp đồng NCC',     'Xem hợp đồng, file scan', 32),
  ('contracts.write', 'Hợp đồng NCC',     'Tạo, sửa, huỷ hợp đồng; gắn đơn đặt hàng', 33),
  ('tracking.import', 'Dữ liệu tracking', 'Nạp tracking, ghép mã NCC/vật tư', 34),
  ('volume.view',     'Khối lượng',       'Xem dashboard khối lượng và giá trị báo nợ', 35)
on conflict (code) do update set feature = excluded.feature, label = excluded.label, sort_order = excluded.sort_order;

-- vai trò hệ thống: chỉ thêm quyền còn thiếu, giữ nguyên các quyền đã chỉnh
update public.app_roles r
set permissions = array(select distinct x from unnest(r.permissions || v.add) x order by 1)
from (values ('requester', '{contracts.view,volume.view}'::text[]),
             ('approver',  '{contracts.view,volume.view}'::text[]),
             ('viewer',    '{contracts.view,volume.view}'::text[])) v(code, add)
where r.code = v.code and r.is_system and not (r.permissions @> v.add);

-- ---------- cài đặt chung ----------
create table if not exists public.app_settings (
  key text primary key,
  value jsonb not null,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id) default auth.uid()
);
insert into public.app_settings (key, value) values ('contract_expiring_days', '30')
on conflict (key) do nothing;

alter table public.app_settings enable row level security;
drop policy if exists app_settings_read on public.app_settings;
create policy app_settings_read on public.app_settings for select to authenticated using (true);
drop policy if exists app_settings_write on public.app_settings;
create policy app_settings_write on public.app_settings for update to authenticated
  using (public.has_perm('admin.catalog')) with check (public.has_perm('admin.catalog'));
grant select, update on public.app_settings to authenticated;
