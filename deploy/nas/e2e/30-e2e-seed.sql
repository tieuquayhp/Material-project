-- Dữ liệu mẫu ẩn danh chỉ dùng cho stack kiểm thử E2E (deploy/nas/e2e). KHÔNG chạy trên DB thật.
\set ON_ERROR_STOP on
insert into auth.users (id, email, encrypted_password) values
  ('00000000-0000-0000-0000-00000000e0a1', 'lap.tv@e2e.test', extensions.crypt('E2e-Mk-2026', extensions.gen_salt('bf'))),
  ('00000000-0000-0000-0000-00000000e0c1', 'admin@e2e.test', extensions.crypt('E2e-Mk-2026', extensions.gen_salt('bf'))),
  ('00000000-0000-0000-0000-00000000e0d1', 'ngung@e2e.test', extensions.crypt('E2e-Mk-2026', extensions.gen_salt('bf')));

update public.profiles p set unit_id = u.id, roles = x.roles, full_name = x.name, is_active = x.active
from (values
  ('00000000-0000-0000-0000-00000000e0a1'::uuid, 'Công ty Tư vấn', '{requester}'::text[], 'Lập TV E2E', true),
  ('00000000-0000-0000-0000-00000000e0c1', 'BĐH dự án Long Phú 1 / Bộ phận vật tư', '{admin}', 'Admin E2E', true),
  ('00000000-0000-0000-0000-00000000e0d1', 'Công ty Tư vấn', '{requester}', 'Ngừng dùng E2E', false)
) as x(id, unit, roles, name, active)
join public.units u on u.name = x.unit
where p.id = x.id;

insert into public.suppliers (code, name) values ('E2E_AN', 'Công ty TNHH Thử E2E An'), ('E2E_BINH', 'Công ty Thử E2E Bình')
on conflict (code) do nothing;
insert into public.materials (code, name, unit) values
  ('E2E-GIAY', 'Giầy bảo hộ thử E2E', 'Đôi'), ('E2E-MU', 'Mũ thử E2E', 'Cái')
on conflict (code) do nothing;

do $$ begin
  assert (select count(*) from public.profiles where id::text like '00000000-0000-0000-0000-00000000e0%' and unit_id is not null) = 3,
    'thiếu hồ sơ người dùng E2E';
end $$;
