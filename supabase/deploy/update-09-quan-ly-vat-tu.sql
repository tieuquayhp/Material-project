-- Cập nhật đợt 9 (2026-11-28): quản lý vật tư, thêm thông tin liên hệ NCC, xoá và mở lại đơn đặt hàng. Dán vào Supabase SQL Editor và bấm Run. Chạy lại nhiều lần vẫn an toàn.

-- Quản lý vật tư: thêm thông tin liên hệ cho nhà cung cấp, cho xoá đơn đặt hàng chưa nhận hàng.
-- Danh mục vật tư / NCC vẫn chỉ quản trị được sửa (policy *_admin có sẵn).

alter table public.suppliers add column if not exists address text not null default '';
alter table public.suppliers add column if not exists phone text not null default '';
alter table public.suppliers add column if not exists email text not null default '';
alter table public.suppliers add column if not exists contact_name text not null default '';
-- số hợp đồng nguyên tắc, tự điền khi in đơn đặt hàng
alter table public.suppliers add column if not exists contract_no text not null default '';
alter table public.suppliers add column if not exists bank_account text not null default '';
alter table public.suppliers add column if not exists note text not null default '';

-- Xoá hẳn đơn: chỉ khi chưa nhận hàng (đơn đã nhận thì huỷ để còn lưu vết)
create or replace function public.delete_purchase_order(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare o purchase_orders;
begin
  select * into o from purchase_orders where id = p_id for update;
  if not found or not can_write_company(o.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if o.status <> 'cancelled' and exists (select 1 from purchase_order_lines where po_id = p_id and qty_received > 0) then
    raise exception 'PO_HAS_RECEIPTS' using errcode = 'P0001';
  end if;
  delete from purchase_orders where id = p_id;
  perform refresh_request_order_status(o.request_id);
end $$;

-- Mở lại đơn đã huỷ
create or replace function public.reopen_purchase_order(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare o purchase_orders;
begin
  select * into o from purchase_orders where id = p_id for update;
  if not found or not can_write_company(o.company_id) then raise exception 'NOT_ALLOWED' using errcode = '42501'; end if;
  if o.status <> 'cancelled' then return; end if;
  update purchase_orders set cancelled_at = null, cancelled_by = null, status = case
      when not exists (select 1 from purchase_order_lines where po_id = p_id and qty_received < qty_ordered) then 'received'
      else 'open' end::po_status
  where id = p_id;
  perform refresh_request_order_status(o.request_id);
end $$;

grant execute on function public.delete_purchase_order(uuid), public.reopen_purchase_order(uuid) to authenticated;
