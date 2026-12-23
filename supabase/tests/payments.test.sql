-- Hồ sơ thanh toán: quyền payments.view / payments.write, một hồ sơ cho mỗi (NCC, đợt), file PDF trong kho payment-files
reset role;
insert into public.suppliers (code, name) values ('TEST-HSTT', 'NCC Hồ sơ thanh toán thử') on conflict (code) do nothing;

do $$ begin
  assert (select count(*) from public.app_permissions where code in ('payments.view', 'payments.write')) = 2, 'thiếu quyền payments.*';
  assert (select permissions @> '{payments.view,payments.write}' from public.app_roles where code = 'vao_so'), 'vao_so có quyền hồ sơ thanh toán';
  assert not (select permissions && '{payments.view,payments.write}' from public.app_roles where code = 'requester'), 'requester mặc định chưa có quyền';
end $$;

-- Quản trị: thêm hồ sơ, chặn trùng (NCC, đợt) và đợt trống
select pg_temp.login('00000000-0000-0000-0000-0000000000c1');
insert into public.payment_dossiers (supplier_id, dot) select id, '30' from public.suppliers where code = 'TEST-HSTT';
do $$ declare d uuid; begin
  select id into d from public.payment_dossiers limit 1;
  begin
    insert into public.payment_dossiers (supplier_id, dot) select id, ' 30 ' from public.suppliers where code = 'TEST-HSTT';
    assert false, 'phải chặn trùng NCC + đợt';
  exception when unique_violation then null; end;
  begin
    insert into public.payment_dossiers (supplier_id, dot) select id, '  ' from public.suppliers where code = 'TEST-HSTT';
    assert false, 'phải chặn đợt trống';
  exception when check_violation then null; end;
  perform public.storage_object_put('payment-files', d::text || '/aa-hstt.pdf', 10, 'application/pdf');
  insert into public.payment_dossier_files (dossier_id, kind, storage_path, file_name, size)
    values (d, 'payment', d::text || '/aa-hstt.pdf', 'HSTT dot 30.pdf', 10);
  begin
    insert into public.payment_dossier_files (dossier_id, kind, storage_path, file_name, size)
      values (d, 'debt', 'khac-thu-muc/bb.pdf', 'sai thu muc.pdf', 10);
    assert false, 'đường dẫn file phải nằm trong thư mục của hồ sơ';
  exception when insufficient_privilege then null; end;
  begin
    insert into public.payment_dossier_files (dossier_id, kind, storage_path, file_name, size)
      values (d, 'khac', d::text || '/bb.pdf', 'sai loai.pdf', 10);
    assert false, 'kind chỉ nhận payment / debt';
  exception when check_violation then null; end;
end $$;
reset role;

-- Người lập (chưa được cấp quyền): không thấy, không ghi được
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
do $$ declare d uuid; begin
  assert (select count(*) from public.payment_dossiers) = 0, 'chưa cấp quyền thì không thấy hồ sơ';
  assert (select count(*) from public.payment_dossier_files) = 0, 'chưa cấp quyền thì không thấy file';
end $$;
reset role;

-- cấp quyền xem cho vai trò requester: xem được, vẫn không ghi được
update public.app_roles set permissions = array(select distinct x from unnest(permissions || '{payments.view}') x) where code = 'requester';
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
do $$ declare d uuid; begin
  select id into d from public.payment_dossiers limit 1;
  assert (select count(*) from public.payment_dossiers) = 1, 'có payments.view thì xem được hồ sơ';
  assert (select count(*) from public.payment_dossier_files where kind = 'payment') = 1, 'xem được file';
  assert public.storage_object_readable('payment-files', d::text || '/aa-hstt.pdf'), 'đọc được file trong kho';
  begin insert into public.payment_dossiers (supplier_id, dot) select id, '31' from public.suppliers where code = 'TEST-HSTT'; assert false, 'chỉ xem thì không được thêm';
  exception when insufficient_privilege then null; end;
  update public.payment_dossiers set dot = 'sửa'; assert (select dot from public.payment_dossiers) = '30', 'chỉ xem thì không sửa được';
  delete from public.payment_dossiers; assert (select count(*) from public.payment_dossiers) = 1, 'chỉ xem thì không xoá được';
  begin perform public.storage_object_put('payment-files', d::text || '/bb.pdf', 10, 'application/pdf'); assert false, 'chỉ xem thì không tải file lên được';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

-- người dùng Vào số (BĐH vật tư): xem và ghi được; xoá file chỉ đánh dấu
update public.profiles set roles = '{vao_so}' where id = '00000000-0000-0000-0000-0000000000a2';
select pg_temp.login('00000000-0000-0000-0000-0000000000a2');
do $$ declare d uuid; f uuid; begin
  select id into d from public.payment_dossiers limit 1;
  assert public.can_write_payments(), 'vao_so ghi được';
  perform public.storage_object_put('payment-files', d::text || '/bb-hsbn.pdf', 20, 'application/pdf');
  insert into public.payment_dossier_files (dossier_id, kind, storage_path, file_name, size)
    values (d, 'debt', d::text || '/bb-hsbn.pdf', 'HSBN dot 30.pdf', 20) returning id into f;
  assert (select count(*) from public.payment_dossier_files) = 2, 'thấy 2 file';
  update public.payment_dossier_files set deleted_at = now() where id = f;
  assert (select count(*) from public.payment_dossier_files where deleted_at is null) = 1, 'file đã xoá không còn trong danh sách (lọc deleted_at is null)';
  update public.payment_dossiers set dot = '30A'; assert (select dot from public.payment_dossiers) = '30A', 'sửa được đợt';
end $$;
reset role;
select 'payments OK';
