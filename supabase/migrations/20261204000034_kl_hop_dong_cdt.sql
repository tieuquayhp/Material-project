-- Khối lượng theo hợp đồng với chủ đầu tư (CĐT), nhập theo từng vật tư ở danh mục Vật tư.
-- Dùng cho cột "KL HĐ với CĐT" và "Tỉ lệ đã cấp / HĐ CĐT" ở trang Khối lượng. Để trống = chưa có số liệu.
alter table public.materials
  add column if not exists qty_owner_contract numeric
  check (qty_owner_contract is null or qty_owner_contract >= 0);
comment on column public.materials.qty_owner_contract is 'Khối lượng theo hợp đồng với chủ đầu tư (cùng đơn vị tính của vật tư), cộng chung cả dự án';
