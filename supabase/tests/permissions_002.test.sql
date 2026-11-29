-- Spec 002: quyền mới và cài đặt chung
reset role;
do $$
begin
  assert (select count(*) from public.app_permissions
          where code in ('contracts.view', 'contracts.write', 'tracking.import', 'volume.view')) = 4, '4 quyền mới';
  assert (select permissions @> '{contracts.view,volume.view}' from public.app_roles where code = 'requester'), 'requester';
  assert (select permissions @> '{contracts.view,volume.view}' from public.app_roles where code = 'approver'), 'approver';
  assert (select permissions @> '{contracts.view,volume.view}' from public.app_roles where code = 'viewer'), 'viewer';
  assert not (select 'contracts.write' = any(permissions) from public.app_roles where code = 'requester'), 'không tự cấp quyền ghi';
  assert (select 'requests.write' = any(permissions) from public.app_roles where code = 'requester'), 'giữ quyền cũ';
  assert (select value from public.app_settings where key = 'contract_expiring_days') = '30'::jsonb, 'cài đặt 30 ngày';
end $$;

select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
do $$
begin
  assert public.has_perm('volume.view') and public.has_perm('contracts.view'), 'Lập phiếu xem được';
  assert not public.has_perm('tracking.import'), 'Lập phiếu không nạp tracking';
  assert (select count(*) from public.app_settings) >= 1, 'đọc được cài đặt';
  update public.app_settings set value = '5' where key = 'contract_expiring_days';
  assert (select value from public.app_settings where key = 'contract_expiring_days') = '30'::jsonb, 'không sửa được cài đặt';
end $$;
select pg_temp.login('00000000-0000-0000-0000-0000000000c1');
do $$ begin assert public.has_perm('tracking.import'), 'admin có mọi quyền'; end $$;
reset role;
