-- Tăng tốc phân quyền dòng (RLS) — không đổi phạm vi dữ liệu mỗi người được xem.
--
-- Vấn đề: các chính sách SELECT gọi hàm security definer (auth_sees_all, auth_company, has_perm,
-- can_view_request, can_see_contract) cho TỪNG DÒNG. Mỗi lần gọi tốn ~0,2–0,5 ms, nên danh sách
-- phiếu / hợp đồng / khối lượng mất hàng trăm ms chỉ để kiểm tra quyền.
-- Cách sửa: bọc các hàm không phụ thuộc dòng trong (select …) để Postgres tính MỘT lần mỗi truy vấn
-- (initPlan); với hợp đồng, tính sẵn danh sách id được xem một lần.
-- Kiểm chứng trên dữ liệu thật (3 tài khoản: quản trị, người lập, người duyệt): kết quả trùng khớp,
-- trang Phiếu 214–600 ms → 2–3 ms ở tầng CSDL.

-- ── Phiếu đề nghị ───────────────────────────────────────────────────────────────────────────────
-- Giống hệt can_view_request(r) nhưng tách phần không phụ thuộc dòng ra để tính một lần.
drop policy if exists requests_select on public.requests;
create policy requests_select on public.requests for select to authenticated
  using ((select public.auth_sees_all())
         or company_id = (select public.auth_company())
         or (status = 'in_review' and public.is_current_approver(id)));

-- lines_write là "for all" nên cũng bị cộng (OR) vào mọi lệnh SELECT → tách thành insert/update/delete.
-- Điều kiện của nó luôn hẹp hơn lines_select nên bỏ khỏi SELECT không đổi kết quả xem.
drop policy if exists lines_write on public.request_lines;
drop policy if exists lines_insert on public.request_lines;
drop policy if exists lines_update on public.request_lines;
drop policy if exists lines_delete on public.request_lines;
create policy lines_insert on public.request_lines for insert to authenticated
  with check (exists (select 1 from public.requests r where r.id = request_id and r.status = 'draft'
                      and public.can_write_company(r.company_id)));
create policy lines_update on public.request_lines for update to authenticated
  using (exists (select 1 from public.requests r where r.id = request_id and r.status = 'draft'
                 and public.can_write_company(r.company_id)))
  with check (exists (select 1 from public.requests r where r.id = request_id and r.status = 'draft'
                      and public.can_write_company(r.company_id)));
create policy lines_delete on public.request_lines for delete to authenticated
  using (exists (select 1 from public.requests r where r.id = request_id and r.status = 'draft'
                 and public.can_write_company(r.company_id)));

-- ── Đơn đặt hàng, giấy vào cổng, định mức ───────────────────────────────────────────────────────
drop policy if exists po_read on public.purchase_orders;
create policy po_read on public.purchase_orders for select to authenticated
  using ((select public.auth_sees_all()) or company_id = (select public.auth_company()));

drop policy if exists gate_passes_read on public.gate_passes;
create policy gate_passes_read on public.gate_passes for select to authenticated
  using ((select public.auth_sees_all()) or company_id = (select public.auth_company()));

drop policy if exists material_baselines_read on public.material_baselines;
create policy material_baselines_read on public.material_baselines for select to authenticated
  using (company_id = (select public.auth_company()) or (select public.auth_sees_all())
         or (select public.has_perm('admin.catalog')));

-- ── Dữ liệu theo dõi (trang Khối lượng) ────────────────────────────────────────────────────────
drop policy if exists tracking_debit_lines_read on public.tracking_debit_lines;
create policy tracking_debit_lines_read on public.tracking_debit_lines for select to authenticated
  using ((select public.has_perm('volume.view'))
         and (company_id = (select public.auth_company()) or (select public.auth_sees_all())));

drop policy if exists tracking_supply_events_read on public.tracking_supply_events;
create policy tracking_supply_events_read on public.tracking_supply_events for select to authenticated
  using ((select public.has_perm('volume.view'))
         and (company_id = (select public.auth_company()) or (select public.auth_sees_all())));

drop policy if exists tracking_catalog_aliases_read on public.tracking_catalog_aliases;
create policy tracking_catalog_aliases_read on public.tracking_catalog_aliases for select to authenticated
  using ((select public.has_perm('tracking.import')) or (select public.has_perm('volume.view')));

drop policy if exists tracking_material_map_read on public.tracking_material_map;
create policy tracking_material_map_read on public.tracking_material_map for select to authenticated
  using ((select public.has_perm('tracking.import')) or (select public.has_perm('volume.view')));

drop policy if exists tracking_supplier_map_read on public.tracking_supplier_map;
create policy tracking_supplier_map_read on public.tracking_supplier_map for select to authenticated
  using ((select public.has_perm('tracking.import')) or (select public.has_perm('volume.view')));

drop policy if exists tracking_imports_read on public.tracking_imports;
create policy tracking_imports_read on public.tracking_imports for select to authenticated
  using ((select public.has_perm('tracking.import')));

-- ── Hợp đồng NCC ───────────────────────────────────────────────────────────────────────────────
-- Danh sách id hợp đồng người hiện tại được xem — cùng điều kiện với can_see_contract(id),
-- tính một lần mỗi truy vấn thay vì một lần mỗi dòng (hợp đồng, dòng vật tư, công ty, file).
create or replace function public.auth_contract_ids() returns uuid[]
language sql stable security definer set search_path = public as $$
  with f as (select has_perm('contracts.view') v, auth_sees_all() a, auth_company() co)
  select coalesce(array_agg(c.id), '{}'::uuid[])
  from f, supplier_contracts c
  where f.v and (
    f.a
    or exists (select 1 from supplier_contract_companies cc where cc.contract_id = c.id and cc.company_id = f.co)
    or not exists (select 1 from supplier_contract_companies cc where cc.contract_id = c.id))
$$;
revoke all on function public.auth_contract_ids() from public;
grant execute on function public.auth_contract_ids() to authenticated;

drop policy if exists supplier_contracts_read on public.supplier_contracts;
create policy supplier_contracts_read on public.supplier_contracts for select to authenticated
  using (id = any ((select public.auth_contract_ids())::uuid[]));

drop policy if exists supplier_contract_lines_read on public.supplier_contract_lines;
create policy supplier_contract_lines_read on public.supplier_contract_lines for select to authenticated
  using (contract_id = any ((select public.auth_contract_ids())::uuid[]));

drop policy if exists supplier_contract_companies_read on public.supplier_contract_companies;
create policy supplier_contract_companies_read on public.supplier_contract_companies for select to authenticated
  using (contract_id = any ((select public.auth_contract_ids())::uuid[]));

drop policy if exists supplier_contract_files_read on public.supplier_contract_files;
create policy supplier_contract_files_read on public.supplier_contract_files for select to authenticated
  using (deleted_at is null and contract_id = any ((select public.auth_contract_ids())::uuid[]));

notify pgrst, 'reload schema';
