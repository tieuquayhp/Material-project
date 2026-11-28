-- Quản trị người dùng: chỉ admin, tạo tài khoản + hồ sơ, đổi mật khẩu, không tự bỏ quyền admin.
reset role;
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
do $$ begin
  begin perform public.admin_list_users(); raise exception 'phải bị chặn';
  exception when insufficient_privilege then null; end;
end $$;

select pg_temp.login('00000000-0000-0000-0000-0000000000c1');
do $$
declare uid uuid; unit uuid;
begin
  select id into unit from public.units where name = 'Công ty Miền Trung';
  uid := public.admin_create_user('Moi.MT@Test.vn', 'matkhau123', 'Người mới', 'Chỉ huy trưởng', unit, '{approver}');
  assert (select email from public.admin_list_users() where id = uid) = 'moi.mt@test.vn', 'email chuẩn hoá chữ thường';
  assert (select roles from public.profiles where id = uid) = '{approver}', 'vai trò';
  assert (select unit_id from public.profiles where id = uid) = unit, 'đơn vị';
  begin perform public.admin_create_user('moi.mt@test.vn', 'matkhau123', 'x', '', null, '{}'); raise exception 'phải trùng';
  exception when raise_exception then assert sqlerrm = 'DUPLICATE_EMAIL', sqlerrm; end;
  begin perform public.admin_create_user('khac@test.vn', '123', 'x', '', null, '{}'); raise exception 'phải lỗi mật khẩu';
  exception when raise_exception then assert sqlerrm = 'VALIDATION', sqlerrm; end;
  perform public.admin_set_password(uid, 'matkhaumoi1');
  begin
    update public.profiles set roles = '{requester}' where id = '00000000-0000-0000-0000-0000000000c1';
    raise exception 'phải bị chặn';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
  assert (select encrypted_password = extensions.crypt('matkhaumoi1', encrypted_password) from auth.users where email = 'moi.mt@test.vn'), 'mật khẩu mới';
  assert (select count(*) from auth.identities i join auth.users u on u.id = i.user_id where u.email = 'moi.mt@test.vn') = 1, 'identity';
end $$;
\echo admin OK
