-- Lũy kế khối lượng vật tư đầu kỳ (đã báo nợ cho từng thầu phụ) làm căn cứ cột lũy kế trên phiếu đề nghị.
-- Lũy kế kỳ trước của một dòng = lũy kế đầu kỳ của công ty + các phiếu đã duyệt có ngày sau ngày chốt lũy kế.

-- tên bỏ dấu, chữ thường, gộp khoảng trắng (giống fold() trong src/lib/domain/material-match.ts)
create or replace function public.vn_fold(s text) returns text
language sql immutable parallel safe as $$
  select btrim(regexp_replace(regexp_replace(replace(lower(translate(normalize(coalesce(s, ''), NFC),
    'àáảãạăằắẳẵặâầấẩẫậèéẻẽẹêềếểễệìíỉĩịòóỏõọôồốổỗộơờớởỡợùúủũụưừứửữựỳýỷỹỵđÀÁẢÃẠĂẰẮẲẴẶÂẦẤẨẪẬÈÉẺẼẸÊỀẾỂỄỆÌÍỈĨỊÒÓỎÕỌÔỒỐỔỖỘƠỜỚỞỠỢÙÚỦŨỤƯỪỨỬỮỰỲÝỶỸỴĐ',
    'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyydaaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd')),
    '×', 'x'), '[^a-z0-9.,/x*%]+', ' ', 'g'), '\s+', ' ', 'g'))
$$;

-- tên bỏ phần chú thích trong ngoặc ở cuối: "Thép cây D10 CB500V (đơn giá theo kg)" → "thep cay d10 cb500v"
create or replace function public.vn_fold_base(s text) returns text
language sql immutable parallel safe as $$
  select public.vn_fold(regexp_replace(coalesce(s, ''), '\s*\([^()]*\)\s*$', ''))
$$;

create table if not exists public.material_baselines (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  supplier_code text not null default '',
  supplier_id uuid references public.suppliers(id) on delete set null,
  supplier_name text not null default '',
  material_id uuid references public.materials(id) on delete set null,
  name text not null,
  name_key text generated always as (public.vn_fold(name)) stored,
  unit text not null default '',
  qty numeric not null default 0,
  amount numeric,                         -- giá trị lũy kế trước thuế
  to_round int,                           -- đến đợt báo nợ
  as_of date,                             -- ngày cập nhật lũy kế: phiếu sau ngày này mới cộng thêm
  source text not null default '',
  imported_at timestamptz not null default now(),
  imported_by uuid references auth.users(id) default auth.uid()
);
create unique index if not exists material_baselines_uq on public.material_baselines (company_id, supplier_code, name_key);
create index if not exists material_baselines_material on public.material_baselines (company_id, material_id);
create index if not exists material_baselines_key on public.material_baselines (company_id, name_key);

alter table public.request_lines add column if not exists prev_qty numeric;

alter table public.material_baselines enable row level security;
drop policy if exists material_baselines_read on public.material_baselines;
create policy material_baselines_read on public.material_baselines for select to authenticated
  using (company_id = public.auth_company() or public.auth_sees_all() or public.has_perm('admin.catalog'));
-- ghi chỉ qua hàm import_material_baselines

-- Nạp lũy kế từ file JSON (định dạng luy_ke_khoi_luong_vat_tu_theo_thau_phu_import):
-- {xuat_ngay, nguon:{TV:..}, thau_phu:{TV:{vat_tu:[{ma_ncc, ten_ncc, ten_vat_tu, dvt, khoiluong_luy_ke,
--   gia_tri_luy_ke_truoc_thue, den_dot, ngay_cap_nhat:"dd/mm/yyyy"}]}}}
-- Mỗi công ty có trong file được thay toàn bộ lũy kế cũ. Không kiểm tra quyền: chỉ gọi từ SQL Editor hoặc hàm bọc bên dưới.
create or replace function public._load_material_baselines(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare k text; c uuid; n int := 0; matched int := 0; unknown text[] := '{}'; done text[] := '{}';
begin
  if p is null or jsonb_typeof(p->'thau_phu') <> 'object' then
    raise exception 'VALIDATION' using errcode = 'P0001', detail = 'File không đúng định dạng lũy kế (thiếu thau_phu)';
  end if;
  for k in select jsonb_object_keys(p->'thau_phu') loop
    select id into c from companies where code = k;
    if c is null then unknown := unknown || k; continue; end if;
    delete from material_baselines where company_id = c;
    insert into material_baselines (company_id, supplier_code, supplier_id, supplier_name, material_id, name, unit, qty, amount,
                                    to_round, as_of, source)
    select distinct on (x.ncc, vn_fold(x.ten)) c, x.ncc, s.id, x.ten_ncc, m.id, x.ten, x.dvt, x.qty, x.amount, x.dot, x.ngay,
           coalesce(p->'nguon'->>k, '') || case when p ? 'xuat_ngay' then ' (xuất ' || (p->>'xuat_ngay') || ')' else '' end
    from (
      select btrim(coalesce(v->>'ma_ncc', '')) ncc, btrim(coalesce(v->>'ten_ncc', '')) ten_ncc,
             btrim(regexp_replace(v->>'ten_vat_tu', '\s+', ' ', 'g')) ten, btrim(coalesce(v->>'dvt', '')) dvt,
             coalesce((v->>'khoiluong_luy_ke')::numeric, 0) qty, (v->>'gia_tri_luy_ke_truoc_thue')::numeric amount,
             (v->>'den_dot')::int dot,
             case when v->>'ngay_cap_nhat' ~ '^\d{1,2}/\d{1,2}/\d{4}$' then to_date(v->>'ngay_cap_nhat', 'DD/MM/YYYY')
                  when v->>'ngay_cap_nhat' ~ '^\d{4}-\d{2}-\d{2}' then (left(v->>'ngay_cap_nhat', 10))::date end ngay
      from jsonb_array_elements(coalesce(p->'thau_phu'->k->'vat_tu', '[]')) v
      where coalesce(btrim(v->>'ten_vat_tu'), '') <> ''
    ) x
    left join suppliers s on s.code = x.ncc
    -- tìm vật tư trong danh mục: ưu tiên vật tư của đúng NCC, tên đúng trước tên bỏ chú thích trong ngoặc
    left join lateral (
      select m.id from materials m
      where vn_fold(m.name) = vn_fold(x.ten) or vn_fold_base(m.name) = vn_fold_base(x.ten)
         or exists (select 1 from unnest(m.aliases) a where vn_fold(a) = vn_fold(x.ten) or vn_fold_base(a) = vn_fold_base(x.ten))
      order by (s.id is not null and exists (select 1 from supplier_materials sm where sm.material_id = m.id and sm.supplier_id = s.id)) desc,
               (vn_fold(m.name) = vn_fold(x.ten) or exists (select 1 from unnest(m.aliases) a where vn_fold(a) = vn_fold(x.ten))) desc,
               m.name
      limit 1
    ) m on true
    order by x.ncc, vn_fold(x.ten), x.ngay desc nulls last, x.dot desc nulls last
    on conflict (company_id, supplier_code, name_key) do update
      set qty = excluded.qty, amount = excluded.amount, to_round = excluded.to_round, as_of = excluded.as_of;
    done := done || k;
  end loop;
  select count(*), count(material_id) into n, matched from material_baselines b join companies co on co.id = b.company_id
  where co.code = any(done);
  return jsonb_build_object('companies', to_jsonb(done), 'rows', n, 'matched', matched, 'unknown_companies', to_jsonb(unknown));
end $$;

create or replace function public.import_material_baselines(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not has_perm('admin.catalog') then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  return _load_material_baselines(p);
end $$;

-- Lũy kế kỳ trước của từng dòng phiếu (không kiểm tra quyền; dùng trong submit_request và hàm bọc request_cumulative)
-- prev_qty: theo ĐVT của dòng; phiếu thép: prev_pcs (cây), prev_kg (kg), quy đổi qua chiều dài cây × đơn trọng.
create or replace function public._request_cumulative(p_request uuid)
returns table (line_id uuid, prev_qty numeric, prev_pcs numeric, prev_kg numeric, base_qty numeric, base_as_of date)
language sql stable security definer set search_path = public as $$
  with r as (select * from requests where id = p_request),
  l as (
    select l.id, l.material_id, l.bar_length_m * l.unit_weight kpb,
           vn_fold(l.name) k1, vn_fold(coalesce(m.name, l.name)) k2, vn_fold_base(l.name) k3
    from request_lines l left join materials m on m.id = l.material_id
    where l.request_id = p_request
  ),
  b as (
    select l.id, max(b.as_of) as_of, sum(b.qty) qty,
           sum(case vn_fold(b.unit) when 'kg' then b.qty when 'tan' then b.qty * 1000 when 'cay' then b.qty * l.kpb end) kg,
           sum(case vn_fold(b.unit) when 'cay' then b.qty when 'kg' then b.qty / nullif(l.kpb, 0)
                                    when 'tan' then b.qty * 1000 / nullif(l.kpb, 0) end) pcs
    from l join r on true
    join material_baselines b on b.company_id = r.company_id
    left join materials bm on bm.id = b.material_id
    where ((l.material_id is not null and b.material_id = l.material_id) or b.name_key in (l.k1, l.k2)
           or vn_fold(bm.name) in (l.k1, l.k2) or vn_fold_base(b.name) = l.k3)
    group by l.id
  ),
  o as (
    select l.id, sum(coalesce(o.qty_approved, o.qty_requested)) qty, sum(coalesce(o.kg_approved, o.kg_requested)) kg
    from l join r on true left join b on b.id = l.id
    join request_lines o on o.request_id <> r.id
      and ((l.material_id is not null and o.material_id = l.material_id) or vn_fold(o.name) in (l.k1, l.k2))
    join requests orq on orq.id = o.request_id
    where orq.company_id = r.company_id and orq.form_type = r.form_type
      and orq.status in ('approved', 'ordered', 'delivered') and orq.request_date <= r.request_date
      -- đã có lũy kế đầu kỳ: chỉ cộng phiếu sau ngày chốt, trên mọi gói thầu (lũy kế tính cho cả công ty);
      -- chưa có: như trước, phiếu thép tính theo cùng gói thầu
      and (case when b.id is not null then b.as_of is null or orq.request_date > b.as_of
                else r.form_type <> 'steel' or orq.work_item_id is not distinct from r.work_item_id end)
    group by l.id
  )
  select l.id,
         coalesce(b.qty, 0) + coalesce(o.qty, 0),
         round(coalesce(b.pcs, 0)) + coalesce(o.qty, 0),
         round(coalesce(b.kg, 0)) + coalesce(o.kg, 0),
         b.qty, b.as_of
  from l left join b on b.id = l.id left join o on o.id = l.id
$$;

-- dùng cho phiếu nháp (chưa chụp lũy kế): người xem được phiếu mới xem được
create or replace function public.request_cumulative(p_request uuid)
returns table (line_id uuid, prev_qty numeric, prev_pcs numeric, prev_kg numeric, base_qty numeric, base_as_of date)
language sql stable security definer set search_path = public as $$
  select c.* from public._request_cumulative(p_request) c
  where exists (select 1 from requests r where r.id = p_request and can_view_request(r))
$$;

revoke execute on function public._load_material_baselines(jsonb), public._request_cumulative(uuid) from public, anon, authenticated;
grant execute on function public.import_material_baselines(jsonb), public.request_cumulative(uuid) to authenticated;

-- submit_request: chụp lũy kế kỳ trước cho mọi loại phiếu (trước đây chỉ phiếu thép)
create or replace function public.submit_request(p_request uuid) returns public.requests
language plpgsql security definer set search_path = public as $$
declare r requests; wf uuid; first_step int;
begin
  select * into r from requests where id = p_request for update;
  if not found or not can_write_company(r.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if r.status <> 'draft' then raise exception 'NOT_EDITABLE' using errcode = 'P0001'; end if;
  if not exists (select 1 from request_lines where request_id = p_request) then
    raise exception 'VALIDATION' using errcode = 'P0001', detail = 'Phiếu chưa có dòng vật tư';
  end if;
  wf := pick_workflow(r.company_id, r.form_type);
  select min(step_order) into first_step from approval_steps where workflow_id = wf;
  if wf is null or first_step is null then raise exception 'NO_WORKFLOW' using errcode = 'P0001'; end if;

  update request_lines l set prev_qty = c.prev_qty,
    prev_pcs = case when r.form_type = 'steel' then c.prev_pcs end,
    prev_kg = case when r.form_type = 'steel' then c.prev_kg end
  from _request_cumulative(p_request) c where c.line_id = l.id;

  update requests set status = 'in_review', workflow_id = wf, current_step_order = first_step, return_reason = null
  where id = p_request returning * into r;
  insert into approval_actions (request_id, step_order, step_name, action) values (p_request, null, null, 'submit');
  perform notify_step(p_request);
  return r;
end $$;
