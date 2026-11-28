-- Lũy kế đầu kỳ: nạp file, khớp vật tư, cộng phiếu sau ngày chốt, quy đổi thép, chụp khi gửi duyệt, quyền.
reset role;
delete from public.material_baselines; -- bỏ dữ liệu thật nạp bởi update-14
insert into public.materials (name, unit) values ('Xi măng thử LK', 'Bao'), ('Thép thử LK D10', 'Kg');

create temp table t_lk as select $j${
  "xuat_ngay": "2026-11-28", "nguon": {"TV": "tracking_test.csv"},
  "thau_phu": {
    "TV": {"vat_tu": [
      {"ma_ncc": "NCC1", "ten_vat_tu": "Xi mang thu LK", "dvt": "Bao", "khoiluong_luy_ke": 100, "den_dot": 3, "ngay_cap_nhat": "28/10/2026"},
      {"ma_ncc": "NCC2", "ten_vat_tu": "Xi măng  thử LK", "dvt": "Bao", "khoiluong_luy_ke": 20, "den_dot": 1, "ngay_cap_nhat": "01/10/2026"},
      {"ma_ncc": "NCC1", "ten_vat_tu": "Thép thử LK D10 (đơn giá theo kg)", "dvt": "Kg", "khoiluong_luy_ke": 1000, "ngay_cap_nhat": "28/10/2026"},
      {"ma_ncc": "NCC1", "ten_vat_tu": "Vật tư lạ LK", "dvt": "Cái", "khoiluong_luy_ke": 5, "ngay_cap_nhat": "28/10/2026"}
    ]},
    "XX": {"vat_tu": []}
  }}$j$::jsonb j;

do $$ declare res jsonb; begin
  res := public._load_material_baselines((select j from t_lk));
  assert (res->>'rows')::int = 4 and (res->>'matched')::int = 3, 'nạp lũy kế: ' || res::text;
  assert res->'unknown_companies' = '["XX"]', 'báo công ty lạ';
  -- nạp lại không nhân đôi
  res := public._load_material_baselines((select j from t_lk));
  assert (select count(*) from public.material_baselines) = 4, 'nạp lại thay dữ liệu cũ';
  assert (select as_of from public.material_baselines where qty = 100) = '2026-10-28', 'ngày chốt';
end $$;

-- phiếu đã duyệt: một trước ngày chốt (đã nằm trong lũy kế), một sau ngày chốt (cộng thêm)
create temp table t_ids as
with c as (select id from public.companies where code = 'TV'),
     m as (select id from public.materials where name = 'Xi măng thử LK'),
     r1 as (insert into public.requests (form_type, company_id, request_date, status) select 'other', c.id, '2026-10-15', 'approved' from c returning id),
     r2 as (insert into public.requests (form_type, company_id, request_date, status) select 'other', c.id, '2026-11-01', 'approved' from c returning id),
     d1 as (insert into public.requests (form_type, company_id, request_date) select 'other', c.id, '2026-11-20' from c returning id),
     d2 as (insert into public.requests (form_type, company_id, request_date) select 'steel', c.id, '2026-11-20' from c returning id),
     l as (
       insert into public.request_lines (request_id, line_no, material_id, name, unit, qty_requested, qty_approved, bar_length_m, unit_weight)
       select (select id from r1), 1, m.id, 'Xi măng thử LK', 'Bao', 50, 50, null::numeric, null::numeric from m
       union all select (select id from r2), 1, m.id, 'Xi măng thử LK', 'Bao', 40, 30, null, null from m
       union all select (select id from d1), 1, m.id, 'Xi măng thử LK', 'Bao', 10, null, null, null from m
       union all select (select id from d2), 1, null, 'Thép thử LK D10', '', 20, null, 11.7, 0.617
       returning request_id)
select (select id from r1) r1, (select id from r2) r2, (select id from d1) d1, (select id from d2) d2, (select count(*) from l) n;
grant select on t_ids to authenticated;

do $$ begin
  assert (select prev_qty from public._request_cumulative((select d1 from t_ids))) = 150, 'khác: 100 + 20 + 30 sau ngày chốt';
  assert (select prev_kg from public._request_cumulative((select d2 from t_ids))) = 1000, 'thép: kg từ lũy kế';
  assert (select prev_pcs from public._request_cumulative((select d2 from t_ids))) = 139, 'thép: quy đổi cây = 1000 / (11,7 × 0,617)';
end $$;

-- người khác công ty không xem được lũy kế của TV, không được nạp file
select pg_temp.login('00000000-0000-0000-0000-0000000000a2');
do $$ begin
  assert (select count(*) from public.material_baselines) = 0, 'VD không thấy lũy kế TV';
  assert (select count(*) from public.request_cumulative((select d1 from t_ids))) = 0, 'VD không xem được phiếu TV';
  begin
    perform public._request_cumulative((select d1 from t_ids));
    raise exception 'hàm nội bộ phải bị chặn';
  exception when insufficient_privilege then null;
  end;
end $$;

select pg_temp.login('00000000-0000-0000-0000-0000000000a1');
do $$ begin
  assert (select prev_qty from public.request_cumulative((select d1 from t_ids))) = 150, 'người lập TV xem được';
  begin
    perform public.import_material_baselines('{"thau_phu": {}}');
    raise exception 'người lập không được nạp lũy kế';
  exception when insufficient_privilege then null;
  end;
end $$;
-- gửi duyệt chụp lũy kế vào dòng phiếu
select public.submit_request(d1) from t_ids;
reset role;
do $$ begin
  assert (select prev_qty from public.request_lines where request_id = (select d1 from t_ids)) = 150, 'chụp lũy kế khi gửi duyệt';
  assert (select prev_kg is null from public.request_lines where request_id = (select d1 from t_ids)), 'phiếu khác không ghi kg';
end $$;

-- dọn dữ liệu thử
delete from public.approval_actions where request_id in (select unnest(array[r1, r2, d1, d2]) from t_ids);
delete from public.requests where id in (select unnest(array[r1, r2, d1, d2]) from t_ids);
delete from public.material_baselines;
delete from public.materials where name in ('Xi măng thử LK', 'Thép thử LK D10');
\echo material_baselines OK
