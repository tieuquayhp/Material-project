-- Phân quyền theo tính năng: vai trò tự định nghĩa, quyền riêng từng tính năng, quản lý người dùng không cần là quản trị.
reset role;
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
do $$
declare tv uuid := (select id from public.companies where code = 'TV');
        vd uuid := (select id from public.companies where code = 'VD');
begin
  -- vai trò cũ giữ nguyên quyền
  assert public.has_perm('requests.write') and public.has_perm('po.write') and public.has_perm('gate.write'), 'Lập phiếu';
  assert not public.has_perm('materials.write') and not public.has_perm('admin.users'), 'Lập phiếu không có quyền quản trị';
  assert public.has_role('requester') and not public.has_role('admin'), 'has_role cũ';
  assert public.can_write_company(tv) and not public.can_write_company(vd), 'chỉ công ty mình';
  assert 'gate.write' = any(public.my_permissions()), 'my_permissions';
  begin perform public.admin_list_users(); raise exception 'phải bị chặn';
  exception when insufficient_privilege then null; end;
  begin insert into public.app_roles (code, name) values ('x_role', 'X'); raise exception 'phải bị chặn';
  exception when insufficient_privilege then null; end;
end $$;

-- quản trị tạo vai trò mới
reset role;
select pg_temp.login('00000000-0000-0000-0000-0000000000c1');
do $$
begin
  insert into public.app_roles (code, name, permissions, is_system)
    values ('kho', 'Thủ kho', '{po.view,po.write,po.write,materials.view,materials.write}', true);
  assert (select permissions from public.app_roles where code = 'kho') = '{materials.view,materials.write,po.view,po.write}', 'bỏ trùng, sắp xếp';
  assert not (select is_system from public.app_roles where code = 'kho'), 'vai trò mới không phải hệ thống';
  insert into public.app_roles (code, name, permissions) values ('nhan_su', 'Nhân sự', '{admin.users}');
  begin insert into public.app_roles (code, name, permissions) values ('sai', 'Sai', '{khong.co}'); raise exception 'phải lỗi';
  exception when raise_exception then assert sqlerrm = 'VALIDATION', sqlerrm; end;
  begin delete from public.app_roles where code = 'requester'; raise exception 'phải lỗi';
  exception when raise_exception then assert sqlerrm = 'ROLE_SYSTEM', sqlerrm; end;
  update public.app_roles set permissions = '{requests.view}' where code = 'admin';
  assert (select permissions from public.app_roles where code = 'admin') = '{}', 'vai trò Quản trị không sửa quyền';
  begin perform public.admin_create_user('sai.vaitro@test.vn', 'matkhau123', 'x', '', null, '{khongco}'); raise exception 'phải lỗi';
  exception when raise_exception then assert sqlerrm = 'VALIDATION', sqlerrm; end;
  perform public.admin_create_user('kho.tv@test.vn', 'matkhau123', 'Kho TV', 'Thủ kho',
    (select id from public.units where name = 'Công ty Tư vấn'), '{kho}');
  perform public.admin_create_user('nhansu@test.vn', 'matkhau123', 'Nhân sự', '', null, '{nhan_su}');
  begin delete from public.app_roles where code = 'kho'; raise exception 'phải lỗi';
  exception when raise_exception then assert sqlerrm = 'ROLE_IN_USE', sqlerrm; end;
end $$;

-- vai trò Thủ kho: ghi đơn đặt hàng, sửa vật tư; không lập phiếu đề nghị
reset role;
select pg_temp.login((select id::text from auth.users where email = 'kho.tv@test.vn'));
do $$
declare tv uuid := (select id from public.companies where code = 'TV');
begin
  assert public.can_write_company(tv, 'po') and not public.can_write_company(tv, 'requests'), 'quyền theo tính năng';
  assert not public.can_write_company(tv, 'gate'), 'không có quyền giấy vào cổng';
  assert not public.has_role('requester'), 'không phải người lập phiếu';
  insert into public.materials (name, unit) values ('Vật tư thử phân quyền', 'cái');
  update public.materials set unit = 'bộ' where name = 'Vật tư thử phân quyền';
  assert (select unit from public.materials where name = 'Vật tư thử phân quyền') = 'bộ', 'sửa vật tư';
  begin insert into public.work_items (name) values ('HM thử'); raise exception 'phải bị chặn';
  exception when insufficient_privilege then null; end;
end $$;

-- vai trò Nhân sự: quản lý người dùng nhưng không đụng được tài khoản quản trị
reset role;
select pg_temp.login((select id::text from auth.users where email = 'nhansu@test.vn'));
do $$
declare uid uuid; admin_id uuid := '00000000-0000-0000-0000-0000000000c1';
begin
  assert (select count(*) from public.admin_list_users()) > 5, 'xem danh sách';
  uid := public.admin_create_user('moi.nhansu@test.vn', 'matkhau123', 'Mới', '', null, '{requester,approver}');
  perform public.admin_update_user(uid, 'Mới sửa', 'CHT', null, '{viewer}', false);
  assert (select roles from public.profiles where id = uid) = '{viewer}', 'đổi vai trò';
  assert not (select is_active from public.profiles where id = uid), 'đã khoá';
  perform public.admin_set_password(uid, 'matkhaumoi2');
  begin perform public.admin_create_user('leo.quyen@test.vn', 'matkhau123', 'x', '', null, '{admin}'); raise exception 'phải bị chặn';
  exception when insufficient_privilege then null; end;
  begin perform public.admin_update_user(uid, 'x', '', null, '{admin}', true); raise exception 'phải bị chặn';
  exception when insufficient_privilege then null; end;
  begin perform public.admin_update_user(admin_id, 'Admin', '', null, '{viewer}', false); raise exception 'phải bị chặn';
  exception when insufficient_privilege then null; end;
  begin perform public.admin_set_password(admin_id, 'matkhau999'); raise exception 'phải bị chặn';
  exception when insufficient_privilege then null; end;
  update public.app_roles set permissions = '{admin.users,admin.roles}' where code = 'nhan_su';
  assert (select permissions from public.app_roles where code = 'nhan_su') = '{admin.users}', 'không tự nâng quyền vai trò';
  -- sửa thẳng bảng profiles cũng không gán được vai trò Quản trị
  begin
    update public.profiles set roles = '{admin}' where id = uid;
    raise exception 'phải bị chặn';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
  assert (select banned_until > now() + interval '50 years' from auth.users where email = 'moi.nhansu@test.vn'), 'khoá chặn đăng nhập';
end $$;
select pg_temp.login('00000000-0000-0000-0000-0000000000c1');
do $$ begin
  perform public.admin_update_user((select id from public.admin_list_users() where email = 'moi.nhansu@test.vn'), 'Mới', '', null, '{requester}', true);
end $$;
reset role;
do $$ begin
  assert (select banned_until is null from auth.users where email = 'moi.nhansu@test.vn'), 'mở khoá';
  -- dọn dữ liệu thử để các test sau không bị ảnh hưởng
  delete from public.materials where name = 'Vật tư thử phân quyền';
end $$;
\echo permissions OK
