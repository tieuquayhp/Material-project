-- User mẫu cho test: người lập TV, người lập VD, CHT TV, BĐH, Xây lắp, Kinh doanh, PTGĐ, admin
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'lap.tv@test'),
  ('00000000-0000-0000-0000-0000000000a2', 'lap.vd@test'),
  ('00000000-0000-0000-0000-0000000000b1', 'cht.tv@test'),
  ('00000000-0000-0000-0000-0000000000b2', 'bdh@test'),
  ('00000000-0000-0000-0000-0000000000b3', 'xaylap@test'),
  ('00000000-0000-0000-0000-0000000000b4', 'kinhdoanh@test'),
  ('00000000-0000-0000-0000-0000000000b5', 'ptgd@test'),
  ('00000000-0000-0000-0000-0000000000c1', 'admin@test');

update public.profiles p set unit_id = u.id, roles = x.roles, full_name = x.name
from (values
  ('00000000-0000-0000-0000-0000000000a1'::uuid, 'Công ty Tư vấn', '{requester}'::text[], 'Lập TV'),
  ('00000000-0000-0000-0000-0000000000a2', 'Công ty Viễn Đông', '{requester}', 'Lập VD'),
  ('00000000-0000-0000-0000-0000000000b1', 'Công ty Tư vấn', '{approver}', 'CHT TV'),
  ('00000000-0000-0000-0000-0000000000b2', 'BĐH dự án Long Phú 1 / Bộ phận vật tư', '{approver}', 'BĐH'),
  ('00000000-0000-0000-0000-0000000000b3', 'Phòng Xây lắp TCT', '{approver}', 'Xây lắp'),
  ('00000000-0000-0000-0000-0000000000b4', 'Phòng Kinh doanh TCT', '{approver}', 'Kinh doanh'),
  ('00000000-0000-0000-0000-0000000000b5', 'Ban Tổng giám đốc', '{approver}', 'PTGĐ'),
  ('00000000-0000-0000-0000-0000000000c1', 'BĐH dự án Long Phú 1 / Bộ phận vật tư', '{admin}', 'Admin')
) as x(id, unit, roles, name)
join public.units u on u.name = x.unit
where p.id = x.id;

create or replace function pg_temp.login(u text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', u, false), set_config('role', 'authenticated', false)
$$;
