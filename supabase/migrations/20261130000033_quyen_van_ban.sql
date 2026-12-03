-- Quyền cho sổ văn bản đến–đi: gán được cho vai trò ở màn Phân quyền.
-- docs.view: xem; docs.write: thêm/sửa/xoá. Người thuộc đơn vị BĐH / Bộ phận vật tư vẫn được ghi (như trước).
-- Chạy lại nhiều lần vẫn an toàn.
insert into public.app_permissions (code, feature, label, sort_order) values
  ('docs.view',  'Văn bản đến – đi', 'Xem sổ văn bản đến, văn bản đi và tệp đính kèm', 36),
  ('docs.write', 'Văn bản đến – đi', 'Thêm, sửa, xoá văn bản đến / đi và tệp đính kèm', 37)
on conflict (code) do update set feature = excluded.feature, label = excluded.label, sort_order = excluded.sort_order;

-- vai trò hệ thống hiện có: ai cũng xem như trước; chỉ thêm quyền còn thiếu, giữ nguyên phần đã chỉnh
update public.app_roles r
set permissions = array(select distinct x from unnest(r.permissions || v.add) x order by 1)
from (values ('requester', '{docs.view}'::text[]),
             ('approver',  '{docs.view}'::text[]),
             ('viewer',    '{docs.view}'::text[]),
             ('vao_so',    '{docs.view,docs.write}'::text[])) v(code, add)
where r.code = v.code and not (r.permissions @> v.add);

create or replace function public.can_write_docs() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select 'admin' = any(p.roles) or coalesce(u.name like 'BĐH%', false)
                   from profiles p left join units u on u.id = p.unit_id
                   where p.id = auth.uid() and p.is_active), false)
         or public.has_perm('docs.write')
$$;
create or replace function public.can_read_docs() returns boolean
language sql stable security definer set search_path = public as $$
  select public.has_perm('docs.view') or public.can_write_docs()
$$;
