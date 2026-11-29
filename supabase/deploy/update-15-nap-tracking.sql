-- Cập nhật đợt 15 (2026-11-29): quyền mới của spec 002 (hợp đồng NCC, nạp tracking, khối lượng) và chức năng
-- Quản trị > Nạp tracking (lần cấp hàng, dòng báo nợ, lũy kế đầu kỳ từ thư mục Du lieu luy ke).
-- Chạy sau update-14 trong SQL Editor. Chạy lại nhiều lần vẫn an toàn; không xoá dữ liệu đã nạp.

-- Spec 002 — phần nền: quyền mới (hợp đồng NCC, nạp tracking, khối lượng) và bảng cài đặt chung.
-- Bảng hợp đồng được thêm ở US2. Chạy lại nhiều lần vẫn an toàn.

insert into public.app_permissions (code, feature, label, sort_order) values
  ('contracts.view',  'Hợp đồng NCC',     'Xem hợp đồng, file scan', 32),
  ('contracts.write', 'Hợp đồng NCC',     'Tạo, sửa, huỷ hợp đồng; gắn đơn đặt hàng', 33),
  ('tracking.import', 'Dữ liệu tracking', 'Nạp tracking, ghép mã NCC/vật tư', 34),
  ('volume.view',     'Khối lượng',       'Xem dashboard khối lượng và giá trị báo nợ', 35)
on conflict (code) do update set feature = excluded.feature, label = excluded.label, sort_order = excluded.sort_order;

-- vai trò hệ thống: chỉ thêm quyền còn thiếu, giữ nguyên các quyền đã chỉnh
update public.app_roles r
set permissions = array(select distinct x from unnest(r.permissions || v.add) x order by 1)
from (values ('requester', '{contracts.view,volume.view}'::text[]),
             ('approver',  '{contracts.view,volume.view}'::text[]),
             ('viewer',    '{contracts.view,volume.view}'::text[])) v(code, add)
where r.code = v.code and r.is_system and not (r.permissions @> v.add);

-- ---------- cài đặt chung ----------
create table if not exists public.app_settings (
  key text primary key,
  value jsonb not null,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id) default auth.uid()
);
insert into public.app_settings (key, value) values ('contract_expiring_days', '30')
on conflict (key) do nothing;

alter table public.app_settings enable row level security;
drop policy if exists app_settings_read on public.app_settings;
create policy app_settings_read on public.app_settings for select to authenticated using (true);
drop policy if exists app_settings_write on public.app_settings;
create policy app_settings_write on public.app_settings for update to authenticated
  using (public.has_perm('admin.catalog')) with check (public.has_perm('admin.catalog'));
grant select, update on public.app_settings to authenticated;

-- Spec 002 / US1 — Nạp tracking (Du lieu luy ke) vào app: lần cấp hàng, dòng báo nợ, lũy kế đầu kỳ.
-- Luồng: tracking_import_stage (xem trước, chưa ghi bảng thật) → ghép mã NCC/vật tư → tracking_import_apply.
-- Chạy lại nhiều lần vẫn an toàn.

-- ---------- bảng ----------
create table if not exists public.tracking_imports (
  id bigint generated always as identity primary key,
  status text not null default 'staged' check (status in ('staged', 'applied', 'discarded', 'failed')),
  file_name text not null default '',
  storage_path text,
  versions jsonb not null default '{}',
  summary jsonb not null default '{}',
  created_at timestamptz not null default now(),
  created_by uuid references auth.users(id) default auth.uid(),
  applied_at timestamptz,
  applied_by uuid references auth.users(id)
);
create index if not exists tracking_imports_status on public.tracking_imports (status, created_by);

create table if not exists public.tracking_supplier_map (
  ma_ncc text primary key,
  supplier_id uuid not null references public.suppliers(id) on delete cascade,
  confirmed_by uuid references auth.users(id) default auth.uid(),
  confirmed_at timestamptz not null default now()
);

create table if not exists public.tracking_material_map (
  ma_ncc text not null,
  name_key text not null,
  material_id uuid not null references public.materials(id) on delete cascade,
  confirmed_by uuid references auth.users(id) default auth.uid(),
  confirmed_at timestamptz not null default now(),
  primary key (ma_ncc, name_key)
);

create table if not exists public.tracking_catalog_aliases (
  ma_ncc text not null,
  alias_key text not null,
  standard_name text not null,
  unit text not null default '',
  source_file text not null default '',
  primary key (ma_ncc, alias_key)
);

create table if not exists public.tracking_debit_lines (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  round_no int not null,
  ma_ncc text not null,
  supplier_name text not null default '',
  supplier_id uuid references public.suppliers(id) on delete set null,
  item_name text not null,
  name_key text generated always as (public.vn_fold(item_name)) stored,
  occurrence int not null default 1,
  material_id uuid references public.materials(id) on delete set null,
  unit text not null default '',
  doc_date date,
  qty_period numeric not null default 0,
  qty_cum numeric not null default 0,
  amount_period numeric not null default 0,
  amount_cum numeric not null default 0,
  state text not null default 'active' check (state in ('active', 'removed')),
  first_import_id bigint references public.tracking_imports(id),
  last_import_id bigint references public.tracking_imports(id),
  unique (company_id, round_no, ma_ncc, name_key, occurrence)
);
create index if not exists tracking_debit_lines_supplier on public.tracking_debit_lines (company_id, ma_ncc, round_no);
create index if not exists tracking_debit_lines_material on public.tracking_debit_lines (material_id);

create table if not exists public.tracking_supply_events (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  ma_ncc text not null,
  supplier_name text not null default '',
  supplier_id uuid references public.suppliers(id) on delete set null,
  seq_cum int not null,
  round_no int,
  seq_in_round int,
  request_no text not null default '',
  request_date date,
  note text not null default '',
  needs_check boolean not null default false,
  state text not null default 'active' check (state in ('active', 'removed')),
  first_import_id bigint references public.tracking_imports(id),
  last_import_id bigint references public.tracking_imports(id),
  unique (company_id, ma_ncc, seq_cum)
);
create index if not exists tracking_supply_events_supplier on public.tracking_supply_events (supplier_id);

-- staging: cùng cột với bảng thật + import_id; không có quyền đọc trực tiếp, chỉ qua hàm
create table if not exists public.tracking_stage_debit_lines (
  import_id bigint not null references public.tracking_imports(id) on delete cascade,
  company_id uuid not null,
  round_no int not null,
  ma_ncc text not null,
  supplier_name text not null default '',
  supplier_id uuid,
  item_name text,
  name_key text,
  occurrence int not null default 1,
  material_id uuid,
  unit text not null default '',
  doc_date date,
  qty_period numeric not null default 0,
  qty_cum numeric not null default 0,
  amount_period numeric not null default 0,
  amount_cum numeric not null default 0,
  source_row int
);
create index if not exists tracking_stage_debit_lines_imp on public.tracking_stage_debit_lines (import_id);

create table if not exists public.tracking_stage_supply_events (
  import_id bigint not null references public.tracking_imports(id) on delete cascade,
  company_id uuid not null,
  ma_ncc text not null,
  supplier_name text not null default '',
  supplier_id uuid,
  seq_cum int not null,
  round_no int,
  seq_in_round int,
  request_no text not null default '',
  request_date date,
  note text not null default '',
  needs_check boolean not null default false,
  source_row int
);
create index if not exists tracking_stage_supply_events_imp on public.tracking_stage_supply_events (import_id);

create table if not exists public.tracking_stage_ncc_info (
  import_id bigint not null references public.tracking_imports(id) on delete cascade,
  ma_ncc text not null,
  file text not null default '',
  full_name text,
  address text,
  tax_code text,
  representative text,
  contract_no text,
  contract_signed_date date,
  note text,
  primary key (import_id, ma_ncc)
);

create table if not exists public.tracking_stage_catalog (
  import_id bigint not null references public.tracking_imports(id) on delete cascade,
  ma_ncc text not null,
  alias_key text not null,
  standard_name text not null,
  unit text not null default '',
  source_file text not null default '',
  primary key (import_id, ma_ncc, alias_key)
);

-- ---------- quyền đọc ----------
alter table public.tracking_imports enable row level security;
alter table public.tracking_supplier_map enable row level security;
alter table public.tracking_material_map enable row level security;
alter table public.tracking_catalog_aliases enable row level security;
alter table public.tracking_debit_lines enable row level security;
alter table public.tracking_supply_events enable row level security;
alter table public.tracking_stage_debit_lines enable row level security;
alter table public.tracking_stage_supply_events enable row level security;
alter table public.tracking_stage_ncc_info enable row level security;
alter table public.tracking_stage_catalog enable row level security;

drop policy if exists tracking_imports_read on public.tracking_imports;
create policy tracking_imports_read on public.tracking_imports for select to authenticated
  using (public.has_perm('tracking.import'));
drop policy if exists tracking_supplier_map_read on public.tracking_supplier_map;
create policy tracking_supplier_map_read on public.tracking_supplier_map for select to authenticated
  using (public.has_perm('tracking.import') or public.has_perm('volume.view'));
drop policy if exists tracking_material_map_read on public.tracking_material_map;
create policy tracking_material_map_read on public.tracking_material_map for select to authenticated
  using (public.has_perm('tracking.import') or public.has_perm('volume.view'));
drop policy if exists tracking_catalog_aliases_read on public.tracking_catalog_aliases;
create policy tracking_catalog_aliases_read on public.tracking_catalog_aliases for select to authenticated
  using (public.has_perm('tracking.import') or public.has_perm('volume.view'));
drop policy if exists tracking_debit_lines_read on public.tracking_debit_lines;
create policy tracking_debit_lines_read on public.tracking_debit_lines for select to authenticated
  using (public.has_perm('volume.view') and (company_id = public.auth_company() or public.auth_sees_all()));
drop policy if exists tracking_supply_events_read on public.tracking_supply_events;
create policy tracking_supply_events_read on public.tracking_supply_events for select to authenticated
  using (public.has_perm('volume.view') and (company_id = public.auth_company() or public.auth_sees_all()));
-- ghi chỉ qua các hàm tracking_* bên dưới; bảng staging không có policy nên không đọc trực tiếp được

-- ---------- ghép NCC, vật tư ----------
drop function if exists public._tracking_match_material(uuid, text);

-- gợi ý NCC trong danh mục cho một mã tracking: đã ghép → mã trùng → tên trùng (tên đầy đủ trong ncc_info hoặc tên trong file)
create or replace function public._tracking_suggest_supplier(p_ma text, p_names text[]) returns table (id uuid, how text)
language sql stable security definer set search_path = public as $$
  (select m.supplier_id, 'map' from tracking_supplier_map m where m.ma_ncc = p_ma
   union all
   select s.id, 'code' from suppliers s where lower(btrim(s.code)) = lower(btrim(p_ma))
   union all
   select s.id, 'name' from suppliers s
   where vn_fold(s.name) in (select vn_fold(n) from unnest(p_names) n where coalesce(btrim(n), '') <> ''))
  limit 1
$$;

-- gán NCC, vật tư, ĐVT, cờ cần kiểm tra cho dữ liệu đang xem trước (gọi lại sau mỗi lần ghép tay)
create or replace function public._tracking_resolve(p_import bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  -- NCC: chỉ nhận tự động khi đã ghép hoặc trùng mã; trùng tên chỉ là gợi ý chờ xác nhận
  with m as (
    select x.ma_ncc, (select g.id from _tracking_suggest_supplier(x.ma_ncc, '{}') g where g.how in ('map', 'code')) id
    from (select ma_ncc from tracking_stage_debit_lines where import_id = p_import
          union select ma_ncc from tracking_stage_supply_events where import_id = p_import) x
  ), a as (
    update tracking_stage_debit_lines l set supplier_id = m.id from m
    where l.import_id = p_import and l.ma_ncc = m.ma_ncc and l.supplier_id is distinct from m.id returning 1
  )
  update tracking_stage_supply_events e set supplier_id = m.id from m
  where e.import_id = p_import and e.ma_ncc = m.ma_ncc and e.supplier_id is distinct from m.id;

  -- vật tư: ghép tay → tên trong danh mục app → tên chuẩn theo danh_muc_vat_tu của NCC; ĐVT theo danh_muc trước (R5).
  -- Thứ tự ghép giống _load_material_baselines nhưng tính khoá tên một lần rồi nối bằng phép bằng (nhanh với vài nghìn dòng).
  with cat as (
    select ma_ncc, alias_key, standard_name, unit from tracking_stage_catalog where import_id = p_import
    union all
    select a.ma_ncc, a.alias_key, a.standard_name, a.unit from tracking_catalog_aliases a
    where not exists (select 1 from tracking_stage_catalog s where s.import_id = p_import and s.ma_ncc = a.ma_ncc)
  ),
  k as (
    select distinct on (l.ma_ncc, l.name_key) l.ma_ncc, l.name_key, l.item_name, l.supplier_id
    from tracking_stage_debit_lines l where l.import_id = p_import order by l.ma_ncc, l.name_key, l.source_row
  ),
  kc as (
    select k.*, c.standard_name, c.unit cat_unit from k
    left join lateral (
      select c.standard_name, c.unit from cat c
      where c.ma_ncc = k.ma_ncc and c.alias_key in (k.name_key, vn_fold_base(k.item_name))
      order by c.alias_key = k.name_key desc limit 1
    ) c on true
  ),
  -- tên cần tìm: tên trong file (ưu tiên 0), tên chuẩn danh_muc (ưu tiên 1)
  q as (
    select ma_ncc, name_key, supplier_id, 0 src, vn_fold(item_name) qk, vn_fold_base(item_name) qb from kc
    union all
    select ma_ncc, name_key, supplier_id, 1, vn_fold(standard_name), vn_fold_base(standard_name) from kc where standard_name is not null
  ),
  mk as (
    select m.id, m.name, m.is_active, vn_fold(m.name) mk, vn_fold_base(m.name) mb from materials m
    union all
    select m.id, m.name, m.is_active, vn_fold(a), vn_fold_base(a) from materials m cross join unnest(m.aliases) a
  ),
  cand as (
    select q.ma_ncc, q.name_key, q.supplier_id, q.src, mk.id, mk.name, mk.is_active, mk.mk = q.qk exact
    from q join mk on mk.mk = q.qk
    union all
    select q.ma_ncc, q.name_key, q.supplier_id, q.src, mk.id, mk.name, mk.is_active, false
    from q join mk on mk.mb = q.qb and q.qb <> ''
  ),
  best as (
    select distinct on (c.ma_ncc, c.name_key) c.ma_ncc, c.name_key, c.id
    from cand c
    order by c.ma_ncc, c.name_key, c.src,
             (c.supplier_id is not null and exists (select 1 from supplier_materials sm
                                                     where sm.material_id = c.id and sm.supplier_id = c.supplier_id)) desc,
             c.exact desc, c.is_active desc, c.name
  ),
  r as (
    select kc.ma_ncc, kc.name_key, kc.cat_unit, coalesce(mm.material_id, best.id) material_id
    from kc
    left join tracking_material_map mm on mm.ma_ncc = kc.ma_ncc and mm.name_key = kc.name_key
    left join best on best.ma_ncc = kc.ma_ncc and best.name_key = kc.name_key
  )
  update tracking_stage_debit_lines l
  set material_id = r.material_id,
      unit = coalesce(nullif(r.cat_unit, ''), (select m.unit from materials m where m.id = r.material_id), '')
  from r where l.import_id = p_import and l.ma_ncc = r.ma_ncc and l.name_key = r.name_key;

  -- lần cấp cần kiểm tra: ghi chú yêu cầu đối chiếu, hoặc N trùng/không nối tiếp trong (thầu phụ, NCC)
  update tracking_stage_supply_events e
  set needs_check = vn_fold(e.note) like '%doi chieu%'
                    or g.dup or g.gap
  from (select company_id, ma_ncc,
               count(*) <> count(distinct seq_cum) dup,
               max(seq_cum) <> count(distinct seq_cum) or min(seq_cum) <> 1 gap
        from tracking_stage_supply_events where import_id = p_import group by company_id, ma_ncc) g
  where e.import_id = p_import and e.company_id = g.company_id and e.ma_ncc = g.ma_ncc;
end $$;

-- ---------- xem trước ----------
create or replace function public._tracking_preview(p_import bigint) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare imp tracking_imports; dl jsonb; ev jsonb; us jsonb; um jsonb; ni jsonb; be jsonb;
        ev_scope boolean;
begin
  select * into imp from tracking_imports where id = p_import;
  ev_scope := imp.versions ? 'lan_cap';

  -- dòng báo nợ: so với bảng thật theo khoá, chỉ trong các công ty có file
  with s as (select * from tracking_stage_debit_lines where import_id = p_import),
  cos as (select distinct company_id from s),
  cmp as (
    select case when t.id is null then 'new'
                when t.state = 'removed'
                  or (t.item_name, t.supplier_name, t.doc_date, t.qty_period, t.qty_cum, t.amount_period, t.amount_cum, t.unit,
                      t.supplier_id, t.material_id)
                     is distinct from (s.item_name, s.supplier_name, s.doc_date, s.qty_period, s.qty_cum, s.amount_period,
                                       s.amount_cum, s.unit, s.supplier_id, s.material_id) then 'changed'
                else 'unchanged' end k
    from s left join tracking_debit_lines t
      on t.company_id = s.company_id and t.round_no = s.round_no and t.ma_ncc = s.ma_ncc
     and t.name_key = s.name_key and t.occurrence = s.occurrence
    union all
    select 'removed' from tracking_debit_lines t
    where t.state = 'active' and t.company_id in (select company_id from cos)
      and not exists (select 1 from s where s.company_id = t.company_id and s.round_no = t.round_no and s.ma_ncc = t.ma_ncc
                                        and s.name_key = t.name_key and s.occurrence = t.occurrence)
  )
  select jsonb_build_object('new', count(*) filter (where k = 'new'), 'changed', count(*) filter (where k = 'changed'),
                            'unchanged', count(*) filter (where k = 'unchanged'), 'removed', count(*) filter (where k = 'removed'))
  into dl from cmp;

  -- lần cấp: phạm vi = công ty có file báo nợ hoặc có trong file lần cấp (khi có file lần cấp)
  with s as (select distinct on (company_id, ma_ncc, seq_cum) * from tracking_stage_supply_events where import_id = p_import
             order by company_id, ma_ncc, seq_cum, source_row),
  cos as (select company_id from tracking_stage_debit_lines where import_id = p_import
          union select company_id from tracking_stage_supply_events where import_id = p_import),
  cmp as (
    select case when t.id is null then 'new'
                when t.state = 'removed'
                  or (t.round_no, t.seq_in_round, t.request_no, t.request_date, t.note, t.needs_check, t.supplier_name, t.supplier_id)
                     is distinct from (s.round_no, s.seq_in_round, s.request_no, s.request_date, s.note, s.needs_check,
                                       s.supplier_name, s.supplier_id) then 'changed'
                else 'unchanged' end k
    from s left join tracking_supply_events t on t.company_id = s.company_id and t.ma_ncc = s.ma_ncc and t.seq_cum = s.seq_cum
    union all
    select 'removed' from tracking_supply_events t
    where ev_scope and t.state = 'active' and t.company_id in (select company_id from cos)
      and not exists (select 1 from s where s.company_id = t.company_id and s.ma_ncc = t.ma_ncc and s.seq_cum = t.seq_cum)
  )
  select jsonb_build_object('new', count(*) filter (where k = 'new'), 'changed', count(*) filter (where k = 'changed'),
                            'unchanged', count(*) filter (where k = 'unchanged'), 'removed', count(*) filter (where k = 'removed'))
  into ev from cmp;

  -- mã NCC chưa ghép, kèm gợi ý theo tên
  select coalesce(jsonb_agg(jsonb_build_object('maNcc', x.ma_ncc, 'tenNcc', x.ten,
           'suggestion', (select jsonb_build_object('id', s.id, 'name', s.name)
                          from _tracking_suggest_supplier(x.ma_ncc, array[x.ten, n.full_name]) g join suppliers s on s.id = g.id))
         order by x.ma_ncc), '[]')
  into us
  from (select ma_ncc, max(supplier_name) ten from (
          select ma_ncc, supplier_name, supplier_id from tracking_stage_debit_lines where import_id = p_import
          union all select ma_ncc, supplier_name, supplier_id from tracking_stage_supply_events where import_id = p_import) u
        group by ma_ncc having bool_and(supplier_id is null)) x
  left join tracking_stage_ncc_info n on n.import_id = p_import and n.ma_ncc = x.ma_ncc;

  -- tên vật tư chưa khớp danh mục
  select coalesce(jsonb_agg(jsonb_build_object('maNcc', ma_ncc, 'itemName', item_name, 'count', n, 'suggestion', null)
         order by ma_ncc, item_name), '[]')
  into um
  from (select ma_ncc, min(item_name) item_name, count(*) n from tracking_stage_debit_lines
        where import_id = p_import and material_id is null group by ma_ncc, name_key) x;

  -- ncc_info: các trường đang trống của NCC đã ghép có thể điền
  select coalesce(jsonb_agg(jsonb_build_object('maNcc', n.ma_ncc, 'supplierId', s.id,
           'fillFields', to_jsonb(array_remove(array[
              case when s.id is not null and n.address is not null and btrim(s.address) = '' then 'address' end,
              case when s.id is not null and n.tax_code is not null and coalesce(btrim(s.tax_code), '') = '' then 'tax_code' end,
              case when s.id is not null and n.representative is not null and btrim(s.contact_name) = '' then 'contact_name' end,
              case when s.id is not null and n.contract_no is not null and btrim(s.contract_no) = '' then 'contract_no' end], null)),
           'values', jsonb_build_object('address', n.address, 'tax_code', n.tax_code, 'contact_name', n.representative,
                                        'contract_no', n.contract_no, 'contract_signed_date', n.contract_signed_date,
                                        'full_name', n.full_name),
           'createContract', null, 'note', n.note) order by n.ma_ncc), '[]')
  into ni
  from tracking_stage_ncc_info n
  left join lateral (select g.id from _tracking_suggest_supplier(n.ma_ncc, '{}') g where g.how in ('map', 'code')) g on true
  left join suppliers s on s.id = g.id
  where n.import_id = p_import;

  -- lỗi chặn: trùng khoá lần cấp
  select coalesce(jsonb_agg(jsonb_build_object('code', 'TRACKING_DUPLICATE_EVENT',
           'message', format('%s – %s: lần cấp thứ %s xuất hiện %s lần', c.code, d.ma_ncc, d.seq_cum, d.n))), '[]')
  into be
  from (select company_id, ma_ncc, seq_cum, count(*) n from tracking_stage_supply_events where import_id = p_import
        group by 1, 2, 3 having count(*) > 1) d join companies c on c.id = d.company_id;

  return jsonb_build_object(
    'importId', p_import, 'versions', imp.versions, 'debitLines', dl, 'supplyEvents', ev,
    'unmatchedSuppliers', us, 'unmatchedMaterials', um, 'nccInfo', ni, 'alerts', '[]'::jsonb,
    'warnings', coalesce(imp.summary->'warnings', '[]'), 'blockingErrors', be);
end $$;

-- bản xem trước của chính người gọi, còn hạn 24 giờ
create or replace function public._tracking_own_import(p_import bigint) returns tracking_imports
language plpgsql security definer set search_path = public as $$
declare imp tracking_imports;
begin
  if not has_perm('tracking.import') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  select * into imp from tracking_imports where id = p_import for update;
  if not found or imp.status <> 'staged' or imp.created_by is distinct from auth.uid()
     or imp.created_at < now() - interval '24 hours' then
    raise exception 'TRACKING_STALE' using errcode = 'P0001';
  end if;
  return imp;
end $$;

create or replace function public._tracking_cleanup() returns void
language plpgsql security definer set search_path = public as $$
declare i bigint;
begin
  -- bản xem trước quá 24 giờ, hoặc bản cũ của người đang nạp (mỗi người một bản) → huỷ, xoá staging
  for i in update tracking_imports set status = 'discarded'
           where status = 'staged' and (created_at < now() - interval '24 hours' or created_by = auth.uid())
           returning id loop
    perform _tracking_clear_stage(i);
  end loop;
end $$;

create or replace function public._tracking_clear_stage(p_import bigint) returns void
language sql security definer set search_path = public as $$
  delete from tracking_stage_debit_lines where import_id = p_import;
  delete from tracking_stage_supply_events where import_id = p_import;
  delete from tracking_stage_ncc_info where import_id = p_import;
  delete from tracking_stage_catalog where import_id = p_import;
$$;

-- ---------- RPC ----------
-- p: TrackingPayload (contracts/tracking-import.md §2). Ghi staging, trả TrackingPreview.
create or replace function public.tracking_import_stage(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  if not has_perm('tracking.import') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if p is null or jsonb_typeof(p->'debitLines') <> 'array' or jsonb_array_length(p->'debitLines') = 0 then
    raise exception 'TRACKING_NO_FILES' using errcode = 'P0001';
  end if;
  perform _tracking_cleanup();

  insert into tracking_imports (file_name, storage_path, versions, summary)
  values (coalesce(p->>'fileName', ''), nullif(p->>'storagePath', ''), coalesce(p->'versions', '{}'),
          jsonb_build_object('warnings', coalesce(p->'warnings', '[]')))
  returning id into v_id;

  -- occurrence tính lại theo khoá của CSDL (vn_fold) và thứ tự dòng trong file (R3)
  insert into tracking_stage_debit_lines (import_id, company_id, round_no, ma_ncc, supplier_name, item_name, name_key, occurrence,
                                          doc_date, qty_period, qty_cum, amount_period, amount_cum, source_row)
  select v_id, c.id, x."round", btrim(x."maNcc"), coalesce(btrim(x."tenNcc"), ''),
         btrim(regexp_replace(x."itemName", '\s+', ' ', 'g')), vn_fold(x."itemName"),
         row_number() over (partition by c.id, x."round", btrim(x."maNcc"), vn_fold(x."itemName") order by x."sourceRow", e.ord),
         x."docDate"::date, coalesce(x."qtyPeriod", 0), coalesce(x."qtyCum", 0), coalesce(x."amountPeriod", 0),
         coalesce(x."amountCum", 0), x."sourceRow"
  from jsonb_array_elements(p->'debitLines') with ordinality e(j, ord)
  cross join lateral jsonb_to_record(e.j) as x(company text, "round" int, "maNcc" text, "tenNcc" text,
         "itemName" text, "docDate" text, "qtyPeriod" numeric, "qtyCum" numeric, "amountPeriod" numeric, "amountCum" numeric,
         "sourceRow" int)
  join companies c on c.code = x.company
  where coalesce(btrim(x."maNcc"), '') <> '' and coalesce(btrim(x."itemName"), '') <> '' and x."round" is not null;

  -- ngày lập hồ sơ trống giữ NULL ở dòng báo nợ; khi dựng lũy kế đầu kỳ mới lấy ngày lớn nhất của đợt (R4)

  insert into tracking_stage_supply_events (import_id, company_id, ma_ncc, supplier_name, seq_cum, round_no, seq_in_round,
                                            request_no, request_date, note, source_row)
  select v_id, c.id, btrim(x."maNcc"), coalesce(btrim(x."tenNcc"), ''), x."seqCum", x."round", x."seqInRound",
         coalesce(x."requestNo", ''), x."requestDate"::date, coalesce(x.note, ''), x."sourceRow"
  from jsonb_to_recordset(coalesce(p->'supplyEvents', '[]')) as x(company text, "maNcc" text, "tenNcc" text, "seqCum" int,
         "round" int, "seqInRound" int, "requestNo" text, "requestDate" text, note text, "sourceRow" int)
  join companies c on c.code = x.company
  where coalesce(btrim(x."maNcc"), '') <> '' and x."seqCum" is not null;

  insert into tracking_stage_ncc_info (import_id, ma_ncc, file, full_name, address, tax_code, representative, contract_no,
                                       contract_signed_date, note)
  select distinct on (btrim(x."maNcc")) v_id, btrim(x."maNcc"), coalesce(x.file, ''), x."fullName", x.address, x."taxCode",
         x.representative, x."contractNo", x."contractSignedDate"::date, x.note
  from jsonb_to_recordset(coalesce(p->'nccInfo', '[]')) as x("maNcc" text, file text, "fullName" text, address text,
         "taxCode" text, representative text, "contractNo" text, "contractSignedDate" text, note text)
  where coalesce(btrim(x."maNcc"), '') <> '';

  insert into tracking_stage_catalog (import_id, ma_ncc, alias_key, standard_name, unit, source_file)
  select distinct on (btrim(x."maNcc"), k.key) v_id, btrim(x."maNcc"), k.key, btrim(x."standardName"),
         coalesce(btrim(x.unit), ''), coalesce(x.file, '')
  from jsonb_to_recordset(coalesce(p->'catalog', '[]')) as x("maNcc" text, file text, "standardName" text, unit text, aliases jsonb)
  cross join lateral (
    select vn_fold(x."standardName") key, 0 pri
    union all select vn_fold(a), 1 from jsonb_array_elements_text(coalesce(x.aliases, '[]')) a
  ) k
  where coalesce(btrim(x."maNcc"), '') <> '' and k.key <> ''
  order by btrim(x."maNcc"), k.key, k.pri;

  perform _tracking_resolve(v_id);
  return _tracking_preview(v_id);
end $$;

-- p: [{maNcc, supplierId}] — lưu bảng ghép (nhớ cho các lần sau), trả bản xem trước tính lại
create or replace function public.tracking_map_suppliers(p_import bigint, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform _tracking_own_import(p_import);
  insert into tracking_supplier_map (ma_ncc, supplier_id)
  select btrim(x."maNcc"), x."supplierId" from jsonb_to_recordset(coalesce(p, '[]')) as x("maNcc" text, "supplierId" uuid)
  where coalesce(btrim(x."maNcc"), '') <> '' and x."supplierId" is not null
  on conflict (ma_ncc) do update set supplier_id = excluded.supplier_id, confirmed_by = auth.uid(), confirmed_at = now();
  perform _tracking_resolve(p_import);
  return _tracking_preview(p_import);
end $$;

-- p: [{maNcc, itemName, materialId}]
create or replace function public.tracking_map_materials(p_import bigint, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform _tracking_own_import(p_import);
  insert into tracking_material_map (ma_ncc, name_key, material_id)
  select distinct on (btrim(x."maNcc"), vn_fold(x."itemName")) btrim(x."maNcc"), vn_fold(x."itemName"), x."materialId"
  from jsonb_to_recordset(coalesce(p, '[]')) as x("maNcc" text, "itemName" text, "materialId" uuid)
  where coalesce(btrim(x."maNcc"), '') <> '' and vn_fold(x."itemName") <> '' and x."materialId" is not null
  on conflict (ma_ncc, name_key) do update set material_id = excluded.material_id, confirmed_by = auth.uid(), confirmed_at = now();
  perform _tracking_resolve(p_import);
  return _tracking_preview(p_import);
end $$;

create or replace function public.tracking_import_discard(p_import bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _tracking_own_import(p_import);
  update tracking_imports set status = 'discarded' where id = p_import;
  perform _tracking_clear_stage(p_import);
end $$;

-- Áp dụng bản xem trước vào bảng thật trong một transaction.
-- p: { nccInfo: [{ maNcc, fill: ["address","tax_code","contact_name","contract_no"], createContract }] }
-- Lỗi trong lúc ghi: bảng thật không đổi, lần nạp chuyển "failed", trả { ok: false, error }.
create or replace function public.tracking_import_apply(p_import bigint, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = public as $$
declare imp tracking_imports; pv jsonb; cos uuid[]; ev_cos uuid[]; v_err text; v_detail text; n_base int;
begin
  imp := _tracking_own_import(p_import);
  pv := _tracking_preview(p_import);
  if jsonb_array_length(pv->'blockingErrors') > 0 then
    raise exception 'TRACKING_DUPLICATE_EVENT' using errcode = 'P0001', detail = pv->'blockingErrors'->0->>'message';
  end if;
  select coalesce(array_agg(distinct company_id), '{}') into cos from tracking_stage_debit_lines where import_id = p_import;
  select case when imp.versions ? 'lan_cap'
              then coalesce(array_agg(distinct x), '{}') else '{}' end into ev_cos
  from (select unnest(cos) x union select company_id from tracking_stage_supply_events where import_id = p_import) u;

  begin
    -- 1. dòng báo nợ: thêm mới / cập nhật theo khoá; dòng không còn trong file của công ty có mặt → removed
    insert into tracking_debit_lines as t (company_id, round_no, ma_ncc, supplier_name, supplier_id, item_name, occurrence,
      material_id, unit, doc_date, qty_period, qty_cum, amount_period, amount_cum, state, first_import_id, last_import_id)
    select company_id, round_no, ma_ncc, supplier_name, supplier_id, item_name, occurrence, material_id, unit, doc_date,
           qty_period, qty_cum, amount_period, amount_cum, 'active', p_import, p_import
    from tracking_stage_debit_lines where import_id = p_import
    on conflict (company_id, round_no, ma_ncc, name_key, occurrence) do update
      set supplier_name = excluded.supplier_name, supplier_id = excluded.supplier_id, item_name = excluded.item_name,
          material_id = excluded.material_id, unit = excluded.unit, doc_date = excluded.doc_date,
          qty_period = excluded.qty_period, qty_cum = excluded.qty_cum, amount_period = excluded.amount_period,
          amount_cum = excluded.amount_cum, state = 'active', last_import_id = p_import;
    update tracking_debit_lines t set state = 'removed', last_import_id = p_import
    where t.state = 'active' and t.company_id = any(cos)
      and not exists (select 1 from tracking_stage_debit_lines s where s.import_id = p_import and s.company_id = t.company_id
                        and s.round_no = t.round_no and s.ma_ncc = t.ma_ncc and s.name_key = t.name_key
                        and s.occurrence = t.occurrence);

    -- 2. lần cấp
    insert into tracking_supply_events as t (company_id, ma_ncc, supplier_name, supplier_id, seq_cum, round_no, seq_in_round,
      request_no, request_date, note, needs_check, state, first_import_id, last_import_id)
    select company_id, ma_ncc, supplier_name, supplier_id, seq_cum, round_no, seq_in_round, request_no, request_date, note,
           needs_check, 'active', p_import, p_import
    from tracking_stage_supply_events where import_id = p_import
    on conflict (company_id, ma_ncc, seq_cum) do update
      set supplier_name = excluded.supplier_name, supplier_id = excluded.supplier_id, round_no = excluded.round_no,
          seq_in_round = excluded.seq_in_round, request_no = excluded.request_no, request_date = excluded.request_date,
          note = excluded.note, needs_check = excluded.needs_check, state = 'active', last_import_id = p_import;
    update tracking_supply_events t set state = 'removed', last_import_id = p_import
    where t.state = 'active' and t.company_id = any(ev_cos)
      and not exists (select 1 from tracking_stage_supply_events s where s.import_id = p_import and s.company_id = t.company_id
                        and s.ma_ncc = t.ma_ncc and s.seq_cum = t.seq_cum);

    -- 3. danh mục tên chuẩn của các NCC có file danh_muc trong lần nạp
    delete from tracking_catalog_aliases a
    where a.ma_ncc in (select ma_ncc from tracking_stage_catalog where import_id = p_import);
    insert into tracking_catalog_aliases (ma_ncc, alias_key, standard_name, unit, source_file)
    select ma_ncc, alias_key, standard_name, unit, source_file from tracking_stage_catalog where import_id = p_import;

    -- 4. dựng lại lũy kế đầu kỳ của các công ty có file (R4): mỗi (NCC, vật tư) lấy dòng đợt lớn nhất
    delete from material_baselines where company_id = any(cos);
    insert into material_baselines (company_id, supplier_code, supplier_id, supplier_name, material_id, name, unit, qty, amount,
                                    to_round, as_of, source)
    select distinct on (l.company_id, l.ma_ncc, l.name_key)
           l.company_id, l.ma_ncc, l.supplier_id, l.supplier_name, l.material_id, l.item_name, l.unit, l.qty_cum, l.amount_cum,
           l.round_no,
           coalesce(l.doc_date, (select max(d.doc_date) from tracking_debit_lines d where d.company_id = l.company_id
                                   and d.round_no = l.round_no and d.state = 'active')),
           'tracking #' || p_import
    from tracking_debit_lines l
    where l.state = 'active' and l.company_id = any(cos)
    order by l.company_id, l.ma_ncc, l.name_key, l.round_no desc, l.occurrence desc;
    get diagnostics n_base = row_count;

    -- 5. ncc_info: chỉ điền các trường đang trống mà người dùng đã chọn (FR-001d)
    update suppliers s set
      address = case when 'address' = any(f.fill) and btrim(s.address) = '' and n.address is not null then n.address else s.address end,
      tax_code = case when 'tax_code' = any(f.fill) and coalesce(btrim(s.tax_code), '') = '' and n.tax_code is not null
                      then n.tax_code else s.tax_code end,
      contact_name = case when 'contact_name' = any(f.fill) and btrim(s.contact_name) = '' and n.representative is not null
                          then n.representative else s.contact_name end,
      contract_no = case when 'contract_no' = any(f.fill) and btrim(s.contract_no) = '' and n.contract_no is not null
                         then n.contract_no else s.contract_no end
    from (select btrim(x."maNcc") ma_ncc, array(select jsonb_array_elements_text(coalesce(x.fill, '[]'))) fill
          from jsonb_to_recordset(coalesce(p->'nccInfo', '[]')) as x("maNcc" text, fill jsonb)) f
    join tracking_stage_ncc_info n on n.import_id = p_import and n.ma_ncc = f.ma_ncc
    cross join lateral (select g.id from _tracking_suggest_supplier(f.ma_ncc, '{}') g where g.how in ('map', 'code')) g
    where s.id = g.id and cardinality(f.fill) > 0;

    update tracking_imports
    set status = 'applied', applied_at = now(), applied_by = auth.uid(),
        summary = summary || jsonb_build_object('debitLines', pv->'debitLines', 'supplyEvents', pv->'supplyEvents',
                    'unmatchedSuppliers', jsonb_array_length(pv->'unmatchedSuppliers'),
                    'unmatchedMaterials', jsonb_array_length(pv->'unmatchedMaterials'), 'baselines', n_base,
                    'companies', (select coalesce(jsonb_agg(code order by code), '[]') from companies where id = any(cos)))
    where id = p_import;
    perform _tracking_clear_stage(p_import);
  exception when others then
    get stacked diagnostics v_err = message_text, v_detail = pg_exception_detail;
    update tracking_imports set status = 'failed', summary = summary || jsonb_build_object('error', v_err, 'detail', v_detail)
    where id = p_import;
    perform _tracking_clear_stage(p_import);
    return jsonb_build_object('ok', false, 'error', v_err, 'detail', v_detail);
  end;
  return jsonb_build_object('ok', true, 'summary', (select summary from tracking_imports where id = p_import));
end $$;

revoke execute on function public._tracking_suggest_supplier(text, text[]),
  public._tracking_resolve(bigint), public._tracking_preview(bigint), public._tracking_own_import(bigint),
  public._tracking_cleanup(), public._tracking_clear_stage(bigint) from public, anon, authenticated;
grant execute on function public.tracking_import_stage(jsonb), public.tracking_map_suppliers(bigint, jsonb),
  public.tracking_map_materials(bigint, jsonb), public.tracking_import_discard(bigint),
  public.tracking_import_apply(bigint, jsonb) to authenticated;

-- ---------- Storage: file gốc của từng lần nạp ----------
insert into storage.buckets (id, name, public, file_size_limit)
values ('tracking-imports', 'tracking-imports', false, 52428800)
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit;

drop policy if exists tracking_imports_obj_select on storage.objects;
create policy tracking_imports_obj_select on storage.objects for select to authenticated
  using (bucket_id = 'tracking-imports' and public.has_perm('tracking.import'));
drop policy if exists tracking_imports_obj_insert on storage.objects;
create policy tracking_imports_obj_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'tracking-imports' and public.has_perm('tracking.import')
              and (storage.foldername(name))[1] = auth.uid()::text);
