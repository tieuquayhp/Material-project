-- Spec 002 / US4: thông báo — người nhận theo quyền + phạm vi công ty, tắt từng loại, chống trùng,
-- hợp đồng sắp hết hạn (1 lần/giờ, 1 lần/hợp đồng), thông báo phiếu có tiêu đề + đường dẫn, chỉ thấy của mình
reset role;
delete from public.notifications;
insert into public.suppliers (code, name) values ('T_TB', 'Công ty Thử Thông Báo') on conflict (code) do nothing;
insert into public.materials (code, name, unit) values ('TB-1', 'Ống thử TB', 'Cây'), ('TB-2', 'Van thử TB', 'Cái')
on conflict (code) do nothing;

create temp table t_n as
select (select id from public.companies where code = 'TV') tv, (select id from public.companies where code = 'VD') vd,
       (select id from public.suppliers where code = 'T_TB') sup,
       (select id from public.materials where code = 'TB-1') m1, (select id from public.materials where code = 'TB-2') m2,
       null::bigint imp, null::uuid c_exp;
grant select on t_n to authenticated;

do $$
declare r t_n := (select t from t_n t); c1 uuid; ce uuid; i bigint;
begin
  insert into public.tracking_debit_lines (company_id, round_no, ma_ncc, supplier_name, supplier_id, item_name, occurrence, material_id,
                                           unit, qty_period, qty_cum, amount_period, amount_cum, state)
  values (r.tv, 1, 'T_TB', 'Thử TB', r.sup, 'Ống TB', 1, r.m1, 'Cây', 6, 6, 60, 60, 'active'),
         (r.tv, 2, 'T_TB', 'Thử TB', r.sup, 'Ống TB', 1, r.m1, 'Cây', 2, 8, 20, 80, 'active'),
         (r.tv, 2, 'T_TB', 'Thử TB', r.sup, 'Van TB', 1, r.m2, 'Cái', 2, 2, 20, 20, 'active'),
         (r.vd, 1, 'T_TB', 'Thử TB', r.sup, 'Ống TB', 1, r.m1, 'Cây', 3, 3, 30, 30, 'active');
  -- HĐ chỉ áp dụng TV, Ống 5 cây → TV vượt (8 > 5); Van TV ngoài HĐ; VĐ Ống ngoài HĐ (HĐ không áp dụng VĐ)
  insert into public.supplier_contracts (contract_no, supplier_id) values ('TB-HĐ1', r.sup) returning id into c1;
  insert into public.supplier_contract_companies values (c1, r.tv);
  insert into public.supplier_contract_lines (contract_id, material_id, qty) values (c1, r.m1, 5);
  -- HĐ sắp hết hạn (10 ngày), chỉ TV
  insert into public.supplier_contracts (contract_no, supplier_id, valid_to) values ('TB-HĐ2', r.sup, current_date + 10) returning id into ce;
  insert into public.supplier_contract_companies values (ce, r.tv);

  insert into public.tracking_imports (status, file_name, created_by) values ('staged', 'thu_tb.zip', '00000000-0000-0000-0000-0000000000c1')
  returning id into i;
  insert into public.tracking_stage_debit_lines (import_id, company_id, round_no, ma_ncc) values (i, r.tv, 2, 'T_TB');
  update t_n set imp = i, c_exp = ce;
end $$;

-- người lập TV tắt "ngoài hợp đồng" trước khi nạp
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
select public.set_notification_pref('outside_contract', false);
reset role;

do $$
declare r t_n := (select t from t_n t); n1 int; n2 int;
begin
  assert position('_tracking_notify' in pg_get_functiondef('public.tracking_import_apply(bigint, jsonb)'::regprocedure)) > 0,
    'tracking_import_apply gọi _tracking_notify';
  n1 := public._tracking_notify(r.imp);
  n2 := public._tracking_notify(r.imp);
  assert n1 > 0, 'có thông báo mới';
  assert n2 = 0, 'gọi lại (nạp lại) không sinh thêm ' || n2;

  -- người lập TV (a1): vượt HĐ của TV, không có "ngoài HĐ" (đã tắt), không có gì của VĐ
  assert (select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000a1' and kind = 'over_contract') = 1,
    'a1 nhận vượt HĐ TV';
  assert not exists (select 1 from public.notifications where user_id = '00000000-0000-0000-0000-0000000000a1' and kind = 'outside_contract'),
    'a1 đã tắt ngoài HĐ';
  assert (select title from public.notifications where user_id = '00000000-0000-0000-0000-0000000000a1' and kind = 'over_contract')
    = 'Vượt khối lượng hợp đồng: Ống thử TB', 'tiêu đề vượt HĐ';
  assert (select link from public.notifications where user_id = '00000000-0000-0000-0000-0000000000a1' and kind = 'over_contract')
    = '/khoi-luong/' || r.sup || '/' || r.m1, 'đường dẫn tới chi tiết khối lượng';
  -- người lập VĐ (a2): chỉ "ngoài HĐ" của VĐ (Ống), không thấy của TV
  assert (select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000a2') = 1,
    'a2 chỉ 1 thông báo ' || (select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000a2');
  assert (select body from public.notifications where user_id = '00000000-0000-0000-0000-0000000000a2') like '%VD: đã cấp 3 Cây%',
    'a2: ngoài HĐ ở VĐ';
  -- BĐH (thấy mọi công ty): vượt TV + ngoài HĐ TV (Van) + ngoài HĐ VĐ (Ống)
  assert (select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b2' and kind in ('over_contract', 'outside_contract')) = 3,
    'BĐH nhận 3';
  -- nạp tracking: admin (người nạp + có quyền nạp) nhận đúng 1; người không có quyền nạp không nhận
  assert (select count(*) from public.notifications where user_id = '00000000-0000-0000-0000-0000000000c1' and kind = 'tracking_import') = 1,
    'admin nhận thông báo nạp';
  assert not exists (select 1 from public.notifications where user_id = '00000000-0000-0000-0000-0000000000a1' and kind = 'tracking_import'),
    'a1 không có quyền nạp';
end $$;

-- hợp đồng sắp hết hạn: a1 (TV) nhận 1 lần; gọi lại trong giờ không chạy; quá giờ cũng không trùng; a2 (VĐ) không nhận
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
do $$
declare r t_n := (select t from t_n t);
begin
  assert public.ensure_expiry_notifications() = 1, 'a1 nhận HĐ sắp hết hạn';
  assert public.ensure_expiry_notifications() = 0, 'trong 1 giờ không kiểm tra lại';
end $$;
reset role;
update public.notification_checks set expiry_checked_at = now() - interval '2 hours';
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
do $$
begin
  assert public.ensure_expiry_notifications() = 0, 'không trùng thông báo cho cùng hợp đồng + ngày hết hạn';
  assert (select link from public.notifications where kind = 'contract_expiring') = '/hop-dong/' || (select c_exp from t_n), 'đường dẫn HĐ';
end $$;
select pg_temp.login('00000000-0000-0000-0000-0000000000a2');
do $$
begin
  assert public.ensure_expiry_notifications() = 0, 'a2 không thuộc công ty áp dụng';
end $$;

-- thông báo phiếu do hàm cũ ghi (notify_step/return_request): tự có tiêu đề + đường dẫn; tắt loại thì không ghi
reset role;
do $$
declare q uuid := (select id from public.requests order by created_at limit 1);
begin
  assert q is not null, 'cần một phiếu từ các test trước';
  insert into public.notifications (user_id, request_id, kind) values ('00000000-0000-0000-0000-0000000000b1', q, 'pending_approval');
  assert (select title from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b1' and request_id = q
          order by id desc limit 1) like 'Chờ duyệt: phiếu %', 'tiêu đề chờ duyệt';
  assert (select link from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b1' and request_id = q
          order by id desc limit 1) = '/phieu/' || q, 'đường dẫn phiếu';
  insert into public.notification_prefs (user_id, kind, enabled) values ('00000000-0000-0000-0000-0000000000b1', 'returned', false);
  insert into public.notifications (user_id, request_id, kind) values ('00000000-0000-0000-0000-0000000000b1', q, 'returned');
  assert not exists (select 1 from public.notifications where user_id = '00000000-0000-0000-0000-0000000000b1' and kind = 'returned'),
    'đã tắt "bị trả lại"';
end $$;

-- chỉ đọc/sửa thông báo của mình; đánh dấu đã đọc tất cả → 0 chưa đọc
select pg_temp.login('00000000-0000-0000-0000-0000000000a2');
do $$
declare n int;
begin
  assert not exists (select 1 from public.notifications where user_id <> '00000000-0000-0000-0000-0000000000a2'), 'không thấy của người khác';
  update public.notifications set read_at = now() where user_id = '00000000-0000-0000-0000-0000000000a1';
  get diagnostics n = row_count;
  assert n = 0, 'không sửa được của người khác';
  assert (select count(*) from public.notification_prefs) = 0, 'không thấy cài đặt của người khác';
end $$;
select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
do $$
begin
  assert (select count(*) from public.notifications where read_at is null) >= 2, 'a1 có thông báo chưa đọc';
  assert public.mark_notifications_read() >= 2, 'đánh dấu tất cả';
  assert not exists (select 1 from public.notifications where read_at is null), 'số chưa đọc về 0';
end $$;
reset role;
