-- Văn bản đến/đi: mọi người xem, chỉ BĐH/Quản trị ghi; số không trùng
select pg_temp.login('00000000-0000-0000-0000-0000000000c1');
insert into public.doc_incoming (no, received_date, issuer, content) values (1, '2026-12-01', 'Sở A', 'Nội dung đến 1');
insert into public.doc_outgoing (no, issued_date, content, recipients) values (1, '2026-12-02', 'Nội dung đi 1', '{Đơn vị X,Đơn vị Y}');
do $$ begin
  assert (select count(*) from public.doc_incoming) = 1, 'Quản trị thấy';
  begin insert into public.doc_incoming (no, received_date, content) values (1, '2026-12-03', 'trùng'); assert false, 'phải chặn trùng số';
  exception when unique_violation then null; end;
  begin insert into public.doc_incoming (no, received_date, content) values (2, '2026-12-03', '  '); assert false, 'phải chặn nội dung trống';
  exception when check_violation then null; end;
end $$;
reset role;
-- người lập (công ty TV): xem được, không ghi được
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
do $$ begin
  assert (select count(*) from public.doc_incoming) = 1, 'người lập xem được văn bản đến';
  assert (select count(*) from public.doc_outgoing) = 1, 'người lập xem được văn bản đi';
  begin insert into public.doc_incoming (no, received_date, content) values (9, '2026-12-03', 'x'); assert false, 'người lập không được ghi';
  exception when insufficient_privilege then null; end;
  update public.doc_incoming set content = 'sửa'; assert (select content from public.doc_incoming) = 'Nội dung đến 1', 'người lập không sửa được';
  delete from public.doc_outgoing; assert (select count(*) from public.doc_outgoing) = 1, 'người lập không xoá được';
end $$;
reset role;
-- nhân viên đơn vị BĐH ghi được
update public.profiles set unit_id = (select id from public.units where name like 'BĐH%') where id = '00000000-0000-0000-0000-0000000000a1';
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
do $$ begin
  assert public.can_write_docs(), 'BĐH ghi được';
  insert into public.doc_incoming (no, received_date, content) values (2, '2026-12-04', 'BĐH nhập');
  update public.doc_incoming set content = 'BĐH sửa' where no = 2;
  assert (select content from public.doc_incoming where no = 2) = 'BĐH sửa', 'BĐH sửa';
  delete from public.doc_incoming where no = 2;
  assert not exists (select 1 from public.doc_incoming where no = 2), 'BĐH xoá';
end $$;
reset role;
select 'van_ban OK';

-- quyền docs.* gán được cho vai trò
do $$ begin
  assert (select count(*) from public.app_permissions where code in ('docs.view', 'docs.write')) = 2, 'thiếu quyền docs.*';
  assert (select permissions @> '{docs.view}' from public.app_roles where code = 'requester'), 'requester xem được văn bản';
end $$;

-- tải tệp vào kho doc-files (thư mục = mã văn bản)
select pg_temp.login('00000000-0000-0000-0000-0000000000c1');
do $$ declare d uuid; begin
  select id into d from public.doc_incoming limit 1;
  perform public.storage_object_put('doc-files', d::text || '/x-test.pdf', 10, 'application/pdf');
  assert (select count(*) from storage.objects where bucket_id = 'doc-files') = 1, 'đọc lại tệp trong kho';
end $$;
reset role;
