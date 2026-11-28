-- US4: hồ sơ đính kèm theo quyền phiếu; không xoá hẳn, chỉ đánh dấu huỷ.
reset role;
create temp table _r as select r.id, c.code from public.requests r join public.companies c on c.id = r.company_id;
grant select on _r to authenticated;

select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
insert into public.attachments (request_id, slot, file_name, storage_path)
select id, 'pdn', 'pdn.pdf', id || '/x-pdn.pdf' from _r where code = 'TV' limit 1;
insert into storage.objects (bucket_id, name) select 'attachments', id || '/x-pdn.pdf' from _r where code = 'TV' limit 1;
do $$ begin
  assert (select count(*) from public.attachments) = 1, 'người lập TV thấy file của mình';
  assert (select n from public.request_pdn_files limit 1) = 1, 'view đếm file PĐN';
end $$;

-- TV không được gắn file vào phiếu VD, cả bảng lẫn Storage
do $$ begin
  begin
    insert into public.attachments (request_id, file_name, storage_path) select id, 'a.pdf', id || '/a.pdf' from _r where code = 'VD' limit 1;
    raise exception 'phải bị chặn';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into storage.objects (bucket_id, name) select 'attachments', id || '/a.pdf' from _r where code = 'VD' limit 1;
    raise exception 'phải bị chặn';
  exception when insufficient_privilege then null;
  end;
end $$;

-- Không đổi tên/đường dẫn được, chỉ đánh dấu huỷ
do $$ begin
  begin
    update public.attachments set file_name = 'doi.pdf', removed_at = now(), removed_by = auth.uid();
    raise exception 'phải bị chặn';
  exception when insufficient_privilege then null;
  end;
end $$;
update public.attachments set removed_at = now(), removed_by = auth.uid();
do $$ begin
  assert (select count(*) from public.attachments where removed_at is not null) = 1, 'đánh dấu huỷ được';
  delete from public.attachments;
  assert (select count(*) from public.attachments) = 1, 'không xoá hẳn được';
  assert not exists (select 1 from public.request_pdn_files), 'file đã huỷ không tính';
end $$;

-- VD không thấy file của phiếu TV
select pg_temp.login('00000000-0000-0000-0000-0000000000a2');
do $$ begin assert (select count(*) from public.attachments) = 0, 'VD không thấy file TV'; end $$;
reset role;
select 'attachments OK';
