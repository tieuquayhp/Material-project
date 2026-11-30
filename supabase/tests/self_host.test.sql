-- Spec 003: đăng nhập trong app (app_login), quyền gọi hàm của anon, lưu file qua RLS storage.objects
reset role;
select set_config('request.jwt.claim.sub', '', false), set_config('request.jwt.claims', '', false);
update auth.users set encrypted_password = extensions.crypt('Mk-123456', extensions.gen_salt('bf'))
where email in ('lap.tv@test', 'admin@test', 'lap.vd@test');

-- 1. anon đăng nhập: đúng / sai / khoá tạm / tài khoản ngừng dùng
set role anon;
do $$ declare r record; begin
  select * into r from public.app_login('  LAP.TV@test ', 'Mk-123456');
  assert r.status = 'OK' and r.id = '00000000-0000-0000-0000-0000000000a1', 'đăng nhập đúng: ' || r.status;
  select * into r from public.app_login('lap.tv@test', 'sai');
  assert r.status = 'INVALID' and r.id is null, 'sai mật khẩu';
  select * into r from public.app_login('khongco@test', 'x');
  assert r.status = 'INVALID', 'email không tồn tại';
  select * into r from public.app_login('', '');
  assert r.status = 'INVALID', 'thiếu dữ liệu';
end $$;
-- anon không gọi được hàm nghiệp vụ, không đọc được bảng người dùng
do $$ begin
  begin perform public.has_role('admin'); assert false, 'anon gọi được has_role';
  exception when insufficient_privilege then null; end;
  begin perform 1 from auth.users; assert false, 'anon đọc được auth.users';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
-- last_sign_in_at được cập nhật
do $$ begin
  assert (select last_sign_in_at from auth.users where email = 'lap.tv@test') > now() - interval '1 minute', 'ghi lần đăng nhập';
end $$;

-- hash cũ (bcrypt cost 6) được băm lại cost 12 sau lần đăng nhập đúng; vẫn đăng nhập được, sai vẫn bị từ chối
do $$ declare r record; begin
  assert (select encrypted_password like '$2a$12$%' from auth.users where email = 'lap.tv@test'), 'băm lại cost 12 sau đăng nhập';
  assert (select encrypted_password like '$2a$06$%' from auth.users where email = 'admin@test'), 'chưa đăng nhập thì giữ nguyên hash cũ';
  select * into r from public.app_login('lap.tv@test', 'Mk-123456');
  assert r.status = 'OK', 'đăng nhập lại sau khi băm lại';
  select * into r from public.app_login('lap.tv@test', 'sai');
  assert r.status = 'INVALID', 'sai mật khẩu sau khi băm lại';
end $$;
-- tạo/đổi mật khẩu qua admin dùng cost 12
do $$ declare uid uuid; begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a9', true);
  -- chạy dưới quyền chủ (reset role ở trên); kiểm tra trực tiếp định nghĩa hàm
  assert position('gen_salt(''bf'', 12)' in pg_get_functiondef('public.admin_set_password(uuid,text)'::regprocedure)) > 0, 'admin_set_password cost 12';
  assert position('gen_salt(''bf'', 12)' in pg_get_functiondef(
    (select p.oid from pg_proc p where p.proname = 'admin_create_user' and p.pronamespace = 'public'::regnamespace))) > 0, 'admin_create_user cost 12';
end $$;

-- sai 10 lần → khoá tạm, kể cả khi nhập đúng
set role anon;
do $$ declare r record; begin
  for i in 1..10 loop perform public.app_login('lap.vd@test', 'sai'); end loop;
  select * into r from public.app_login('lap.vd@test', 'Mk-123456');
  assert r.status = 'LOCKED', 'khoá sau 10 lần sai: ' || r.status;
end $$;
reset role;
delete from auth.login_failures where email = 'lap.vd@test';

-- tài khoản ngừng dùng
update public.profiles set is_active = false where id = '00000000-0000-0000-0000-0000000000a2';
set role anon;
do $$ declare r record; begin
  select * into r from public.app_login('lap.vd@test', 'Mk-123456');
  assert r.status = 'DISABLED' and r.id is null, 'ngừng dùng: ' || r.status;
end $$;
reset role;
update public.profiles set is_active = true where id = '00000000-0000-0000-0000-0000000000a2';

-- 2. auth.uid() đọc được request.jwt.claims (cách PostgREST đặt)
select set_config('request.jwt.claim.sub', '', false),
       set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000c1","role":"authenticated"}', false);
set role authenticated;
do $$ begin
  assert auth.uid() = '00000000-0000-0000-0000-0000000000c1', 'auth.uid từ request.jwt.claims';
  assert auth.role() = 'authenticated', 'auth.role';
end $$;

-- 3. lưu file: admin ghi được vào thư mục của mình trong tracking-imports
do $$ declare id uuid; begin
  id := public.storage_object_put('tracking-imports', '00000000-0000-0000-0000-0000000000c1/a.zip', 1000, 'application/zip');
  assert id is not null, 'ghi file';
  assert public.storage_object_readable('tracking-imports', '00000000-0000-0000-0000-0000000000c1/a.zip'), 'đọc lại được';
  begin perform public.storage_object_put('tracking-imports', '00000000-0000-0000-0000-0000000000c1/a.zip', 1, 'x');
    assert false, 'ghi trùng';
  exception when others then assert sqlerrm = 'DUPLICATE', sqlerrm; end;
  begin perform public.storage_object_put('tracking-imports', '00000000-0000-0000-0000-0000000000c1/../x.zip', 1, 'x');
    assert false, 'đường dẫn ..';
  exception when others then assert sqlerrm = 'INVALID_PATH', sqlerrm; end;
  begin perform public.storage_object_put('tracking-imports', '/etc/passwd', 1, 'x');
    assert false, 'đường dẫn tuyệt đối';
  exception when others then assert sqlerrm = 'INVALID_PATH', sqlerrm; end;
  begin perform public.storage_object_put('tracking-imports', '00000000-0000-0000-0000-0000000000c1/b.zip', 999999999, 'x');
    assert false, 'quá dung lượng';
  exception when others then assert sqlerrm = 'FILE_TOO_LARGE', sqlerrm; end;
  begin perform public.storage_object_put('khong-co', 'a/b', 1, 'x'); assert false, 'bucket lạ';
  exception when others then assert sqlerrm = 'BUCKET_NOT_FOUND', sqlerrm; end;
  -- ghi vào thư mục người khác: RLS chặn
  begin perform public.storage_object_put('tracking-imports', '00000000-0000-0000-0000-0000000000a1/c.zip', 1, 'x');
    assert false, 'ghi thư mục người khác';
  exception when insufficient_privilege then null; end;
  -- huỷ siêu dữ liệu khi ghi đĩa lỗi
  perform public.storage_object_abort('tracking-imports', '00000000-0000-0000-0000-0000000000c1/a.zip');
  assert not public.storage_object_readable('tracking-imports', '00000000-0000-0000-0000-0000000000c1/a.zip'), 'đã huỷ';
end $$;
reset role;

-- người lập phiếu (không có quyền tracking.import) không ghi/đọc được file tracking
insert into storage.objects (bucket_id, name, owner) values ('tracking-imports', '00000000-0000-0000-0000-0000000000c1/z.zip', '00000000-0000-0000-0000-0000000000c1');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}', false);
set role authenticated;
do $$ begin
  assert not public.storage_object_readable('tracking-imports', '00000000-0000-0000-0000-0000000000c1/z.zip'), 'a1 không đọc được';
  begin perform public.storage_object_put('tracking-imports', '00000000-0000-0000-0000-0000000000a1/d.zip', 1, 'x');
    assert false, 'a1 ghi được';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
select set_config('request.jwt.claims', '', false);
