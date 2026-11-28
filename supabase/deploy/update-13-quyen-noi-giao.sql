-- Cập nhật đợt 13 (2026-11-28): người có quyền Sửa danh mục chung được sửa người nhận hàng, địa điểm giao hàng. Chạy sau update-11 và update-12. Chạy lại nhiều lần vẫn an toàn.

-- Người nhận hàng, địa điểm giao hàng nằm trong trang Danh mục chung nên dùng quyền admin.catalog như các danh mục khác.
drop policy if exists delivery_options_admin on public.delivery_options;
create policy delivery_options_admin on public.delivery_options for all to authenticated
  using (public.has_perm('admin.catalog')) with check (public.has_perm('admin.catalog'));
