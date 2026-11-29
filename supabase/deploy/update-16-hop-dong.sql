-- Cập nhật đợt 16 (2026-11-29): Hợp đồng NCC — hợp đồng nguyên tắc/mua bán/phụ lục, danh mục vật tư theo hợp đồng
-- (không lưu đơn giá), file scan, gắn hợp đồng vào đơn đặt hàng; nạp tracking có thể tạo hợp đồng từ ncc_info.
-- Chạy sau update-15 trong SQL Editor. Chạy lại nhiều lần vẫn an toàn.
-- LƯU Ý: nếu chạy lại update-15 thì phải chạy lại update-16, vì update-16 gắn bước tạo hợp đồng vào hàm nạp tracking.

-- Spec 002 / US2 — Hợp đồng NCC: hợp đồng nguyên tắc / mua bán / phụ lục, công ty áp dụng, dòng vật tư (không có đơn giá),
-- file scan, gắn đơn đặt hàng. Ghi chỉ qua hàm RPC. Chạy lại nhiều lần vẫn an toàn.

-- ---------- bảng ----------
create table if not exists public.supplier_contracts (
  id uuid primary key default gen_random_uuid(),
  contract_no text not null check (btrim(contract_no) <> ''),
  no_key text generated always as (public.vn_fold(contract_no)) stored,
  kind text not null default 'framework' check (kind in ('framework', 'sale', 'appendix')),
  parent_id uuid references public.supplier_contracts(id),
  supplier_id uuid not null references public.suppliers(id),
  signed_date date,
  valid_from date,
  valid_to date,
  note text not null default '',
  source text not null default 'manual' check (source in ('manual', 'ncc_info')),
  source_ref text not null default '',
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid() references auth.users(id),
  updated_at timestamptz not null default now(),
  updated_by uuid default auth.uid() references auth.users(id),
  cancelled_at timestamptz,
  cancelled_by uuid references auth.users(id),
  cancel_reason text not null default '',
  check (valid_to is null or valid_from is null or valid_to >= valid_from),
  check ((kind = 'appendix') = (parent_id is not null))
);
create unique index if not exists supplier_contracts_no on public.supplier_contracts (no_key);
create index if not exists supplier_contracts_supplier on public.supplier_contracts (supplier_id);
create index if not exists supplier_contracts_parent on public.supplier_contracts (parent_id);

create table if not exists public.supplier_contract_companies (
  contract_id uuid not null references public.supplier_contracts(id) on delete cascade,
  company_id uuid not null references public.companies(id),
  primary key (contract_id, company_id)
);

create table if not exists public.supplier_contract_lines (
  id uuid primary key default gen_random_uuid(),
  contract_id uuid not null references public.supplier_contracts(id) on delete cascade,
  line_no int not null default 1,
  material_id uuid not null references public.materials(id),
  unit text not null default '',
  qty numeric check (qty is null or qty > 0),
  note text not null default '',
  unique (contract_id, material_id)
);
create index if not exists supplier_contract_lines_material on public.supplier_contract_lines (material_id);

create table if not exists public.supplier_contract_files (
  id uuid primary key default gen_random_uuid(),
  contract_id uuid not null references public.supplier_contracts(id) on delete cascade,
  storage_path text not null unique,
  file_name text not null,
  mime text not null default '',
  size bigint not null default 0,
  uploaded_at timestamptz not null default now(),
  uploaded_by uuid default auth.uid() references auth.users(id),
  deleted_at timestamptz,
  deleted_by uuid references auth.users(id)
);
create index if not exists supplier_contract_files_contract on public.supplier_contract_files (contract_id) where deleted_at is null;

alter table public.purchase_orders add column if not exists contract_id uuid references public.supplier_contracts(id);
create index if not exists purchase_orders_contract on public.purchase_orders (contract_id);

-- ---------- kiểm tra ----------
-- phụ lục: hợp đồng gốc cùng NCC, không phải phụ lục
create or replace function public.check_supplier_contract() returns trigger
language plpgsql set search_path = public as $$
declare par supplier_contracts;
begin
  if new.kind = 'appendix' then
    select * into par from supplier_contracts where id = new.parent_id;
    if not found or par.kind = 'appendix' or par.supplier_id <> new.supplier_id or par.id = new.id then
      raise exception 'CONTRACT_APPENDIX_PARENT' using errcode = 'P0001';
    end if;
  end if;
  new.updated_at := now();
  new.updated_by := coalesce(auth.uid(), new.updated_by);
  return new;
end $$;
drop trigger if exists supplier_contracts_check on public.supplier_contracts;
create trigger supplier_contracts_check before insert or update on public.supplier_contracts
  for each row execute function public.check_supplier_contract();

-- đơn đặt hàng gắn hợp đồng: cùng NCC, hợp đồng không huỷ (chỉ kiểm tra khi đổi hợp đồng hoặc NCC)
create or replace function public.check_po_contract() returns trigger
language plpgsql set search_path = public as $$
declare c supplier_contracts;
begin
  if new.contract_id is null then return new; end if;
  if tg_op = 'UPDATE' and new.contract_id is not distinct from old.contract_id
     and new.supplier_id = old.supplier_id then
    return new;
  end if;
  select * into c from supplier_contracts where id = new.contract_id;
  if not found or c.supplier_id <> new.supplier_id or c.cancelled_at is not null then
    raise exception 'CONTRACT_SUPPLIER_MISMATCH' using errcode = 'P0001';
  end if;
  return new;
end $$;
drop trigger if exists purchase_orders_contract_check on public.purchase_orders;
create trigger purchase_orders_contract_check before insert or update on public.purchase_orders
  for each row execute function public.check_po_contract();

drop trigger if exists supplier_contracts_audit on public.supplier_contracts;
create trigger supplier_contracts_audit after insert or update or delete on public.supplier_contracts
  for each row execute function public.audit_row();
drop trigger if exists supplier_contract_lines_audit on public.supplier_contract_lines;
create trigger supplier_contract_lines_audit after insert or update or delete on public.supplier_contract_lines
  for each row execute function public.audit_row();
drop trigger if exists supplier_contract_files_audit on public.supplier_contract_files;
create trigger supplier_contract_files_audit after insert or update or delete on public.supplier_contract_files
  for each row execute function public.audit_row();

-- ---------- quyền đọc ----------
-- xem: có quyền contracts.view và (xem mọi công ty, hoặc hợp đồng áp dụng cho công ty mình, hoặc chưa gắn công ty nào)
create or replace function public.can_see_contract(p_id uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select has_perm('contracts.view') and (
    auth_sees_all()
    or exists (select 1 from supplier_contract_companies cc where cc.contract_id = p_id and cc.company_id = auth_company())
    or not exists (select 1 from supplier_contract_companies cc where cc.contract_id = p_id))
$$;

alter table public.supplier_contracts enable row level security;
alter table public.supplier_contract_companies enable row level security;
alter table public.supplier_contract_lines enable row level security;
alter table public.supplier_contract_files enable row level security;

drop policy if exists supplier_contracts_read on public.supplier_contracts;
create policy supplier_contracts_read on public.supplier_contracts for select to authenticated
  using (public.can_see_contract(id));
drop policy if exists supplier_contract_companies_read on public.supplier_contract_companies;
create policy supplier_contract_companies_read on public.supplier_contract_companies for select to authenticated
  using (public.can_see_contract(contract_id));
drop policy if exists supplier_contract_lines_read on public.supplier_contract_lines;
create policy supplier_contract_lines_read on public.supplier_contract_lines for select to authenticated
  using (public.can_see_contract(contract_id));
drop policy if exists supplier_contract_files_read on public.supplier_contract_files;
create policy supplier_contract_files_read on public.supplier_contract_files for select to authenticated
  using (deleted_at is null and public.can_see_contract(contract_id));
-- thêm file: quyền contracts.write; xoá: chỉ đánh dấu deleted_at qua hàm delete_contract_file
drop policy if exists supplier_contract_files_insert on public.supplier_contract_files;
create policy supplier_contract_files_insert on public.supplier_contract_files for insert to authenticated
  with check (public.has_perm('contracts.write') and deleted_at is null and public.can_see_contract(contract_id)
              and storage_path like contract_id::text || '/%');
grant select on public.supplier_contracts, public.supplier_contract_companies, public.supplier_contract_lines,
  public.supplier_contract_files to authenticated;
grant insert on public.supplier_contract_files to authenticated;

-- ---------- trạng thái (tính theo ngày, không lưu) ----------
create or replace view public.supplier_contracts_v with (security_invoker = true) as
select c.*,
  case when c.cancelled_at is not null then 'cancelled'
       when c.valid_from is not null and current_date < c.valid_from then 'not_started'
       when c.valid_to is not null and current_date > c.valid_to then 'expired'
       when c.valid_to is not null and c.valid_to - current_date <=
            coalesce((select (s.value #>> '{}')::int from public.app_settings s where s.key = 'contract_expiring_days'), 30)
         then 'expiring'
       else 'active' end as status,
  s.name as supplier_name,
  p.contract_no as parent_no
from public.supplier_contracts c
join public.suppliers s on s.id = c.supplier_id
left join public.supplier_contracts p on p.id = c.parent_id;
grant select on public.supplier_contracts_v to authenticated;

-- Khối lượng hợp đồng hiệu lực của (NCC, công ty, vật tư): tổng qty của hợp đồng gốc + phụ lục còn hiệu lực
-- (active/expiring, không huỷ) áp dụng cho công ty đó. Trả NULL khi không giới hạn (có dòng qty NULL),
-- 'none' (số 0 dòng) → trả -1 để phân biệt "không có trong hợp đồng".
create or replace function public.contract_qty(p_supplier uuid, p_company uuid, p_material uuid) returns numeric
language sql stable security definer set search_path = public as $$
  with l as (
    select cl.qty from supplier_contract_lines cl
    join supplier_contracts_v c on c.id = cl.contract_id
    where c.supplier_id = p_supplier and cl.material_id = p_material and c.status in ('active', 'expiring')
      and (exists (select 1 from supplier_contract_companies cc where cc.contract_id = c.id and cc.company_id = p_company)
           or not exists (select 1 from supplier_contract_companies cc where cc.contract_id = c.id))
  )
  select case when not exists (select 1 from l) then -1
              when exists (select 1 from l where qty is null) then null
              else (select sum(qty) from l) end
$$;

-- ---------- RPC ----------
-- p: {id, contract_no, kind, parent_id, supplier_id, signed_date, valid_from, valid_to, note,
--     company_ids:[uuid], lines:[{material_id, unit, qty, note}]}. Trả id hợp đồng.
create or replace function public.save_contract(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := nullif(p->>'id', '')::uuid;
  v_old supplier_contracts;
  v_no text := btrim(coalesce(p->>'contract_no', ''));
  v_kind text := coalesce(nullif(p->>'kind', ''), 'framework');
  v_parent uuid := nullif(p->>'parent_id', '')::uuid;
  v_supplier uuid := nullif(p->>'supplier_id', '')::uuid;
begin
  if not has_perm('contracts.write') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if v_no = '' or v_supplier is null or v_kind not in ('framework', 'sale', 'appendix') then
    raise exception 'VALIDATION' using errcode = 'P0001';
  end if;
  if v_kind <> 'appendix' then v_parent := null; end if;
  if v_kind = 'appendix' and v_parent is null then raise exception 'CONTRACT_APPENDIX_PARENT' using errcode = 'P0001'; end if;
  if nullif(p->>'valid_from', '') is not null and nullif(p->>'valid_to', '') is not null
     and (p->>'valid_to')::date < (p->>'valid_from')::date then
    raise exception 'VALIDATION' using errcode = 'P0001', detail = 'valid_to';
  end if;
  if exists (select 1 from supplier_contracts where no_key = vn_fold(v_no) and id is distinct from v_id) then
    raise exception 'CONTRACT_DUPLICATE_NO' using errcode = 'P0001';
  end if;

  if v_id is null then
    insert into supplier_contracts (contract_no, kind, parent_id, supplier_id, signed_date, valid_from, valid_to, note)
    values (v_no, v_kind, v_parent, v_supplier, nullif(p->>'signed_date', '')::date, nullif(p->>'valid_from', '')::date,
            nullif(p->>'valid_to', '')::date, coalesce(p->>'note', ''))
    returning id into v_id;
  else
    select * into v_old from supplier_contracts where id = v_id for update;
    if not found or not can_see_contract(v_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
    if v_old.cancelled_at is not null then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
    -- đổi NCC khi đã có đơn đặt hàng hoặc phụ lục gắn vào thì không cho
    if v_old.supplier_id <> v_supplier and (exists (select 1 from purchase_orders where contract_id = v_id)
                                            or exists (select 1 from supplier_contracts where parent_id = v_id)) then
      raise exception 'CONTRACT_SUPPLIER_MISMATCH' using errcode = 'P0001';
    end if;
    update supplier_contracts set contract_no = v_no, kind = v_kind, parent_id = v_parent, supplier_id = v_supplier,
      signed_date = nullif(p->>'signed_date', '')::date, valid_from = nullif(p->>'valid_from', '')::date,
      valid_to = nullif(p->>'valid_to', '')::date, note = coalesce(p->>'note', '')
    where id = v_id;
  end if;

  delete from supplier_contract_companies where contract_id = v_id;
  insert into supplier_contract_companies (contract_id, company_id)
  select distinct v_id, x::uuid from jsonb_array_elements_text(coalesce(p->'company_ids', '[]')) x where x <> '';

  -- dòng vật tư: thay toàn bộ theo danh sách gửi lên, giữ id dòng cũ khi trùng vật tư
  delete from supplier_contract_lines l where l.contract_id = v_id
    and l.material_id not in (select (x->>'material_id')::uuid from jsonb_array_elements(coalesce(p->'lines', '[]')) x
                              where nullif(x->>'material_id', '') is not null);
  insert into supplier_contract_lines as t (contract_id, line_no, material_id, unit, qty, note)
  select v_id, x.ord::int, (x.j->>'material_id')::uuid,
         coalesce(nullif(btrim(x.j->>'unit'), ''), (select m.unit from materials m where m.id = (x.j->>'material_id')::uuid), ''),
         nullif(x.j->>'qty', '')::numeric, coalesce(x.j->>'note', '')
  from jsonb_array_elements(coalesce(p->'lines', '[]')) with ordinality x(j, ord)
  where nullif(x.j->>'material_id', '') is not null
  on conflict (contract_id, material_id) do update
    set line_no = excluded.line_no, unit = excluded.unit, qty = excluded.qty, note = excluded.note;

  return v_id;
end $$;

create or replace function public.cancel_contract(p_id uuid, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not has_perm('contracts.write') or not can_see_contract(p_id) then
    raise exception 'NOT_ALLOWED' using errcode = '42501';
  end if;
  update supplier_contracts set cancelled_at = now(), cancelled_by = auth.uid(), cancel_reason = coalesce(btrim(p_reason), '')
  where id = p_id and cancelled_at is null;
  if not found then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
end $$;

create or replace function public.delete_contract_file(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare f supplier_contract_files;
begin
  select * into f from supplier_contract_files where id = p_id and deleted_at is null;
  if not found or not has_perm('contracts.write') or not can_see_contract(f.contract_id) then
    raise exception 'NOT_ALLOWED' using errcode = '42501';
  end if;
  update supplier_contract_files set deleted_at = now(), deleted_by = auth.uid() where id = p_id;
end $$;

-- gắn / bỏ gắn hợp đồng cho đơn đặt hàng (quyền ghi đơn của công ty đơn)
create or replace function public.link_po_contract(p_po uuid, p_contract uuid) returns void
language plpgsql security definer set search_path = public as $$
declare o purchase_orders;
begin
  select * into o from purchase_orders where id = p_po for update;
  if not found or not can_write_company(o.company_id, 'po') then
    raise exception 'NOT_ALLOWED' using errcode = '42501';
  end if;
  if p_contract is not null and not can_see_contract(p_contract) then
    raise exception 'CONTRACT_SUPPLIER_MISMATCH' using errcode = 'P0001';
  end if;
  update purchase_orders set contract_id = p_contract where id = p_po;
end $$;

revoke execute on function public.contract_qty(uuid, uuid, uuid) from anon;
grant execute on function public.save_contract(jsonb), public.cancel_contract(uuid, text),
  public.delete_contract_file(uuid), public.link_po_contract(uuid, uuid), public.contract_qty(uuid, uuid, uuid),
  public.can_see_contract(uuid) to authenticated;

-- ---------- Storage: file scan hợp đồng ----------
insert into storage.buckets (id, name, public, file_size_limit)
values ('contract-files', 'contract-files', false, 20971520)
on conflict (id) do update set public = false;

drop policy if exists contract_files_obj_select on storage.objects;
create policy contract_files_obj_select on storage.objects for select to authenticated
  using (bucket_id = 'contract-files'
         and exists (select 1 from public.supplier_contracts c where c.id::text = (storage.foldername(name))[1]));
drop policy if exists contract_files_obj_insert on storage.objects;
create policy contract_files_obj_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'contract-files' and public.has_perm('contracts.write')
              and exists (select 1 from public.supplier_contracts c where c.id::text = (storage.foldername(name))[1]));

-- ---------- Nạp tracking: tạo hợp đồng nguyên tắc từ ncc_info (research R9) ----------
-- p: { nccInfo: [{ maNcc, createContract: true }] }. Bỏ qua khi NCC chưa ghép, ncc_info không có số hợp đồng,
-- hoặc đã có hợp đồng cùng số. Công ty áp dụng = các công ty có dữ liệu tracking của NCC trong lần nạp.
create or replace function public._tracking_create_contracts(p_import bigint, p jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare r record; v_id uuid; n int := 0;
begin
  for r in
    select n.*, g.id supplier_id
    from jsonb_to_recordset(coalesce(p->'nccInfo', '[]')) as f("maNcc" text, "createContract" boolean)
    join tracking_stage_ncc_info n on n.import_id = p_import and n.ma_ncc = btrim(f."maNcc")
    cross join lateral (select g.id from _tracking_suggest_supplier(n.ma_ncc, '{}') g where g.how in ('map', 'code')) g
    where coalesce(f."createContract", false) and coalesce(btrim(n.contract_no), '') <> ''
      and not exists (select 1 from supplier_contracts c where c.no_key = vn_fold(n.contract_no))
  loop
    insert into supplier_contracts (contract_no, kind, supplier_id, signed_date, note, source, source_ref)
    values (btrim(r.contract_no), 'framework', r.supplier_id, r.contract_signed_date, coalesce(r.note, ''), 'ncc_info', r.file)
    returning id into v_id;
    insert into supplier_contract_companies (contract_id, company_id)
    select v_id, company_id from tracking_stage_debit_lines where import_id = p_import and ma_ncc = r.ma_ncc
    union select v_id, company_id from tracking_stage_supply_events where import_id = p_import and ma_ncc = r.ma_ncc;
    n := n + 1;
  end loop;
  return n;
end $$;
revoke execute on function public._tracking_create_contracts(bigint, jsonb) from public, anon, authenticated;

-- Gắn vào hàm đang chạy (giữ nguyên phần thân của đợt 15):
--  _tracking_preview: createContract = đề xuất số hợp đồng + ngày ký + đã có hay chưa;
--  tracking_import_apply: tạo hợp đồng ngay trước khi đánh dấu applied, ghi số hợp đồng đã tạo vào summary.
do $$
declare def text; new_def text;
begin
  def := pg_get_functiondef('public._tracking_preview(bigint)'::regprocedure);
  if position('_tracking_contract_hint' in def) = 0 then
    new_def := replace(def, '''createContract'', null',
      '''createContract'', /*_tracking_contract_hint*/ case when s.id is not null and coalesce(btrim(n.contract_no), '''') <> '''' then '
      || 'jsonb_build_object(''contractNo'', n.contract_no, ''signedDate'', n.contract_signed_date, '
      || '''exists'', exists (select 1 from supplier_contracts sc where sc.no_key = vn_fold(n.contract_no))) end');
    if new_def = def then raise exception 'không tìm thấy createContract trong _tracking_preview'; end if;
    execute new_def;
  end if;

  def := pg_get_functiondef('public.tracking_import_apply(bigint, jsonb)'::regprocedure);
  if position('_tracking_create_contracts' in def) = 0 then
    new_def := replace(def, '    update tracking_imports
    set status = ''applied''',
      '    n_contracts := _tracking_create_contracts(p_import, p);
    update tracking_imports
    set status = ''applied''');
    new_def := replace(new_def, '''baselines'', n_base,', '''baselines'', n_base, ''contracts'', n_contracts,');
    new_def := replace(new_def, 'n_base int;', 'n_base int; n_contracts int := 0;');
    if position('n_contracts int' in new_def) = 0 or position('_tracking_create_contracts(p_import, p)' in new_def) = 0
       or position('''contracts'', n_contracts' in new_def) = 0 then
      raise exception 'không gắn được bước tạo hợp đồng vào tracking_import_apply';
    end if;
    execute new_def;
  end if;
end $$;
