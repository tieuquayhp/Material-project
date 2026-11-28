-- Dữ liệu khởi tạo: công ty, đơn vị, hạng mục, quy trình duyệt mặc định.
-- User mẫu chỉ dùng cho môi trường local (supabase start); KHÔNG chạy phần user mẫu trên production.

insert into public.companies (code, name, number_suffix, number_aliases) values
  ('TV', 'Tư vấn',     'TV',   '{BĐTV}'),
  ('VD', 'Viễn Đông',  'BĐVĐ', '{VD,BĐVD}'),
  ('MT', 'Miền Trung', 'BĐMT', '{MT}')
on conflict (code) do nothing;

insert into public.units (name, company_id, sees_all_companies)
select 'Công ty ' || c.name, c.id, false from public.companies c
on conflict (name) do nothing;
insert into public.units (name, sees_all_companies) values
  ('BĐH dự án Long Phú 1 / Bộ phận vật tư', true),
  ('Phòng Xây lắp TCT', true),
  ('Phòng Kinh doanh TCT', true),
  ('Ban Tổng giám đốc', true)
on conflict (name) do nothing;

insert into public.work_items (name, aliases) values
  ('Early Work', '{}'),
  ('Gói thầu T8', '{}'),
  ('Power House', '{}'),
  ('Mương cáp, nhà PHB', '{"Nhà PHB mương cáp","Nhà PHB"}'),
  ('Bê tông đúc sẵn', '{"Bê tông đúc sẳn - hệ thống dapbank trong site"}'),
  ('Lắp dựng Woshop trong site', '{}'),
  ('Tài sản, công cụ dụng cụ', '{}'),
  ('Pipe Racks', '{}'),
  ('Chưa phân loại', '{}')
on conflict (name) do nothing;

-- Quy trình mặc định theo khối chữ ký trên mẫu phiếu BDCC
with wf as (
  insert into public.approval_workflows (company_id, form_type, name, version)
  select null, null, 'Quy trình mặc định', 1
  where not exists (select 1 from public.approval_workflows where is_active and company_id is null and form_type is null)
  returning id
)
insert into public.approval_steps (workflow_id, step_order, name, assignee_unit_id, assignee_same_company, can_edit_approved_qty, comment_only, signature_key)
select wf.id, s.ord, s.name, u.id, s.same, s.edit, s.comment, s.sig
from wf cross join (values
  (1, 'Chỉ huy trưởng đơn vị',          null,                                          true,  true,  false, 'chi_huy_truong'),
  (2, 'BĐH dự án / Bộ phận vật tư',      'BĐH dự án Long Phú 1 / Bộ phận vật tư',       false, true,  false, 'bdh_vat_tu'),
  (3, 'Ý kiến Phòng Xây lắp TCT',        'Phòng Xây lắp TCT',                           false, false, true,  'xay_lap'),
  (4, 'Phòng Kinh doanh TCT',            'Phòng Kinh doanh TCT',                        false, false, false, 'kinh_doanh'),
  (5, 'Phó Tổng giám đốc phụ trách',     'Ban Tổng giám đốc',                           false, false, false, 'ptgd')
) as s(ord, name, unit_name, same, edit, comment, sig)
left join public.units u on u.name = s.unit_name;
