-- US5: đơn đặt hàng gắn phiếu đã duyệt, cảnh báo đặt vượt, trạng thái phiếu tự cập nhật.
reset role;
insert into public.suppliers (code, name) values ('NCC1', 'NCC Một'), ('NCC2', 'NCC Hai') on conflict do nothing;
create temp table t_po as
select r.id as req, (select id from public.suppliers where code = 'NCC1') as s1, (select id from public.suppliers where code = 'NCC2') as s2,
  (select id from public.request_lines where request_id = r.id and line_no = 1) as l1,
  (select id from public.request_lines where request_id = r.id and line_no = 2) as l2,
  null::uuid as po1, null::uuid as po2
from public.requests r join public.companies c on c.id = r.company_id
where c.code = 'TV' and r.request_no_seq = 128;
update public.requests set status = 'approved' where id = (select req from t_po);
update public.request_lines set qty_requested = 10, qty_approved = 10 where id = (select l1 from t_po);
update public.request_lines set qty_requested = 5, qty_approved = 5 where id = (select l2 from t_po);
grant select, update on t_po to authenticated;

select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
-- đơn 1: đặt 6/10 dòng 1 → phiếu thành Đã đặt hàng, số tự sinh ĐH-0001
update t_po set po1 = public.save_purchase_order(jsonb_build_object('request_id', req, 'supplier_id', s1,
  'lines', jsonb_build_array(jsonb_build_object('request_line_id', l1, 'name', 'Dây điện', 'unit', 'Mét', 'qty_ordered', 6)))) ;
do $$ begin
  assert (select po_no from public.purchase_orders where id = (select po1 from t_po)) = 'ĐH-0001', 'số đơn tự sinh';
  assert (select qty_ordered from public.request_line_progress where request_line_id = (select l1 from t_po)) = 6, 'đã đặt 6/10';
  assert (select status from public.requests where id = (select req from t_po)) = 'ordered', 'phiếu thành Đã đặt hàng';
end $$;

-- đơn 2 đặt thêm 5 → vượt 10, phải xác nhận
do $$ begin
  begin
    perform public.save_purchase_order(jsonb_build_object('request_id', req, 'supplier_id', s2,
      'lines', jsonb_build_array(jsonb_build_object('request_line_id', l1, 'name', 'Dây điện', 'qty_ordered', 5)))) from t_po;
    raise exception 'phải bị chặn';
  exception when raise_exception then if sqlerrm <> 'PO_OVER_ORDERED' then raise; end if; end;
end $$;
update t_po set po2 = public.save_purchase_order(jsonb_build_object('request_id', req, 'supplier_id', s2, 'over_confirmed', true,
  'lines', jsonb_build_array(jsonb_build_object('request_line_id', l1, 'name', 'Dây điện', 'qty_ordered', 4),
    jsonb_build_object('request_line_id', l2, 'name', 'Ống gân', 'qty_ordered', 5))));
do $$ begin
  assert (select po_no from public.purchase_orders where id = (select po2 from t_po)) = 'ĐH-0002', 'số đơn thứ 2';
  assert (select count(*) from public.purchase_order_lines where po_id = (select po2 from t_po)) = 2, 'đơn 2 có 2 dòng';
end $$;

-- nhận đủ cả hai đơn → phiếu Đã giao đủ, đơn Đã nhận đủ
select public.receive_purchase_order(po1, (select jsonb_agg(jsonb_build_object('id', id, 'qty_received', qty_ordered)) from public.purchase_order_lines where po_id = (select po1 from t_po))) from t_po;
do $$ begin assert (select status from public.requests where id = (select req from t_po)) = 'ordered', 'mới nhận một đơn'; end $$;
select public.receive_purchase_order(po2, (select jsonb_agg(jsonb_build_object('id', id, 'qty_received', qty_ordered)) from public.purchase_order_lines where po_id = (select po2 from t_po))) from t_po;
do $$ begin
  assert (select status from public.purchase_orders where id = (select po2 from t_po)) = 'received', 'đơn đã nhận đủ';
  assert (select status from public.requests where id = (select req from t_po)) = 'delivered', 'phiếu Đã giao đủ';
end $$;

-- sửa đơn giữ số đã nhận; không ghi thẳng vào bảng được
update t_po set po1 = public.save_purchase_order(jsonb_build_object('id', po1, 'request_id', req, 'supplier_id', s1, 'note', 'sửa',
  'lines', jsonb_build_array(jsonb_build_object('request_line_id', l1, 'name', 'Dây điện', 'unit', 'Mét', 'qty_ordered', 6))));
do $$ begin
  assert (select qty_received from public.purchase_order_lines where po_id = (select po1 from t_po)) = 6, 'giữ số đã nhận khi sửa';
  begin
    insert into public.purchase_orders (po_no, company_id, supplier_id) select 'X', company_id, supplier_id from public.purchase_orders limit 1;
    raise exception 'phải bị chặn';
  exception when insufficient_privilege then null;
  end;
end $$;

-- VD không thấy và không sửa được đơn của TV
select pg_temp.login('00000000-0000-0000-0000-0000000000a2');
do $$ begin
  assert (select count(*) from public.purchase_orders) = 0, 'VD không thấy đơn TV';
  begin perform public.cancel_purchase_order((select po1 from t_po)); raise exception 'phải bị chặn';
  exception when insufficient_privilege then null; end;
end $$;

-- huỷ cả hai đơn: phiếu đã giao đủ thì giữ nguyên; phiếu đang đặt hàng thì về Đã duyệt
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
reset role;
update public.requests set status = 'ordered' where id = (select req from t_po);
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
select public.cancel_purchase_order(po1), public.cancel_purchase_order(po2) from t_po;
do $$ begin
  assert (select status from public.requests where id = (select req from t_po)) = 'approved', 'huỷ hết đơn thì về Đã duyệt';
  assert (select qty_ordered from public.request_line_progress where request_line_id = (select l1 from t_po)) = 0, 'đơn huỷ không tính';
end $$;
-- mở lại đơn đã huỷ: đơn đã nhận đủ quay về Đã nhận đủ; đơn đã nhận hàng không xoá được, chỉ huỷ
select public.reopen_purchase_order(po2) from t_po;
do $$ begin
  assert (select status from public.purchase_orders where id = (select po2 from t_po)) = 'received', 'mở lại giữ trạng thái nhận';
  begin perform public.delete_purchase_order((select po2 from t_po)); raise exception 'phải bị chặn';
  exception when raise_exception then
    if sqlerrm <> 'PO_HAS_RECEIPTS' then raise; end if;
  end;
end $$;
-- đơn đã huỷ thì xoá được
select public.delete_purchase_order(po1) from t_po;
do $$ begin assert not exists (select 1 from public.purchase_orders where id = (select po1 from t_po)), 'đã xoá đơn huỷ'; end $$;
reset role;
select 'purchase_orders OK';
