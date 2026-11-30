-- Ban điều hành (BĐH) là bên thứ 4 nhận báo nợ cùng Tư vấn / Viễn Đông / Miền Trung (vd: Đá mi giao thẳng cho Ban điều hành).
-- Thêm vào danh mục công ty để nạp tracking (file tracking_bao_no_BDH_vN.csv) và thống kê tổng quan khớp tổng.
-- Không tạo đơn vị riêng: người dùng BĐH vẫn thuộc đơn vị "BĐH dự án / Bộ phận vật tư" (không gắn công ty).
-- Chạy lại nhiều lần vẫn an toàn.
insert into public.companies (code, name, number_suffix, number_aliases) values
  ('BDH', 'Ban điều hành', 'BĐH', '{BDH}')
on conflict (code) do nothing;
