-- Chạy SAU KHI đã tạo tài khoản của bạn ở Authentication → Users (Add user → Create new user).
-- Đổi email bên dưới thành email bạn vừa tạo, rồi bấm Run.
update public.profiles p
set roles = '{admin,requester,approver}',
    full_name = coalesce(nullif(p.full_name, ''), 'Quản trị'),
    unit_id = (select id from public.units where name = 'BĐH dự án Long Phú 1 / Bộ phận vật tư')
from auth.users u
where u.id = p.id and u.email = 'EMAIL_CUA_BAN@example.com';

-- Kiểm tra: phải ra 1 dòng có roles = {admin,requester,approver}
select u.email, p.roles, un.name as don_vi
from public.profiles p join auth.users u on u.id = p.id left join public.units un on un.id = p.unit_id;
