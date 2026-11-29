# Research: 002 — Hợp đồng NCC, lũy kế cấp hàng từ tracking, dashboard & thông báo

Khảo sát dữ liệu thật tại `Long Phu/Du lieu luy ke/` ngày 2026-11-29 (chỉ đọc).

## R1. Nguồn dữ liệu và phiên bản

- **Decision**: Đọc 5 loại file: `tracking_bao_no_{TV,VD,MT}_vNN.csv`,
  `tracking_lan_cap_hang_thau_phu_vNN.csv`, `ncc_info_<NCC>.json`, `danh_muc_vat_tu_<NCC>[_vN].json`,
  `NCC_INDEX.json`. Với mỗi loại (và mỗi NCC với hai loại JSON), chọn hậu tố `_vNN` lớn nhất; không hậu tố
  = v1. Bỏ qua `*.bak_*`, `_luu_tru/`, `_to_delete/`, `rebuild_*/` và mọi loại `tracking_luy_ke_*`.
- **Rationale**: Mỗi file `tracking_bao_no_*` chứa toàn bộ NCC của công ty đó (TV v72: 318 dòng/26 NCC;
  VĐ v74: 484 dòng/27 NCC; MT v25: 126 dòng/13 NCC), nên bản mới nhất là ảnh chụp đầy đủ. Con trỏ
  `tracking_bao_no_*_hien_hanh` trong `NCC_INDEX.json` ghi phiên bản tại thời điểm cập nhật từng NCC, đã
  cũ (ví dụ TruongThinh trỏ TV v22), nên không dùng để chọn file.
- **Alternatives**: Dùng con trỏ trong `NCC_INDEX.json` — loại vì lệch phiên bản; đọc
  `tracking_luy_ke_*` theo NCC — loại vì trùng thông tin với `tracking_bao_no_*` và cấu trúc khác nhau giữa
  các NCC.

## R2. Đọc CSV

- **Decision**: Tự viết parser RFC 4180: bỏ BOM `﻿`, ô có ngoặc kép, dấu phẩy và xuống dòng trong ô,
  `""` thoát ngoặc kép. Số dạng `28900000` / `1.5` (dấu chấm thập phân, không phân tách nghìn); ngày
  `dd/mm/yyyy` hoặc `yyyy-mm-dd`, ô trống → null.
- **Rationale**: Định dạng do chính quy trình HSBN sinh ra, cố định; tránh phụ thuộc mới.
- **Alternatives**: `papaparse` (dự phòng nếu gặp ca lạ).

## R3. Khoá nhận diện và dòng trùng

- **Decision**:
  - Lần cấp: `(company, ma_ncc, lan_cap_hang_luy_ke)`. Trùng khoá trong file → lỗi chặn.
  - Dòng báo nợ: `(company, so_dot, ma_ncc, vn_fold(ten_vat_tu), occurrence)`, trong đó `occurrence` là
    thứ tự xuất hiện của cùng khoá trong file (1, 2, …).
- **Rationale**: VĐ v74 có 2 cặp dòng trùng `(đợt, NCC, vật tư)`, là dữ liệu hợp lệ (cùng vật tư, hai
  dòng trong một đợt). Giữ cả hai, không gộp, để tổng khớp tracking (SC-002). Lần nạp sau nếu thứ tự giữ
  nguyên thì nhận diện ổn định; nếu đổi, thể hiện thành "Thay đổi", không mất số liệu.
- **Alternatives**: Gộp các dòng trùng (sai số lũy kế từng dòng); báo lỗi (chặn dữ liệu đúng).

## R4. Nối với lũy kế đầu kỳ hiện có

- **Decision**: Sau khi áp dụng, dựng lại `material_baselines` cho mỗi công ty có trong lần nạp: với mỗi
  `(ma_ncc, name_key)` lấy dòng có `so_dot` lớn nhất (nếu bằng nhau lấy `occurrence` lớn nhất) →
  `qty = khoiluong_luy_ke`, `amount = gia_tri_luy_ke`, `to_round = so_dot`,
  `as_of = ngay_lap_ho_so` (trống thì lấy ngày lớn nhất của đợt đó trong file),
  `source = 'tracking #<import_id>'`.
- **Rationale**: `_request_cumulative` đã cộng "đầu kỳ + phiếu duyệt sau ngày chốt"; chỉ cần thay nguồn
  đầu kỳ. Không sửa logic phiếu, không cộng trùng (FR-006). Chức năng nạp JSON cũ giữ làm dự phòng.
- **Alternatives**: Viết lại `_request_cumulative` đọc thẳng bảng báo nợ — rủi ro hồi quy với phiếu.

## R5. Đơn vị tính

- **Decision**: File báo nợ không có cột ĐVT. Lấy ĐVT theo thứ tự: `danh_muc_vat_tu_<NCC>` (khớp
  `ten_chuan` hoặc `alias`) → vật tư đã ghép trong danh mục app → trống (đánh dấu cần kiểm tra).
- **Rationale**: Đúng nguồn chuẩn của quy trình HSBN.

## R6. Ghép mã NCC và tên vật tư

- **Decision**:
  - Bảng `tracking_supplier_map(ma_ncc → supplier_id)`. Lần đầu tự đề xuất theo `suppliers.code = ma_ncc`,
    rồi `vn_fold(suppliers.name)` khớp `ten_day_du` trong `ncc_info`; người dùng xác nhận/sửa trên màn hình
    xem trước.
  - Vật tư: dùng lại thứ tự ghép đang có trong `_load_material_baselines` (tên đúng → tên bỏ chú thích →
    `materials.aliases`, ưu tiên vật tư thuộc NCC), cộng thêm alias trong `danh_muc_vat_tu_<NCC>`. Ghép tay
    lưu vào `tracking_material_map(ma_ncc, name_key → material_id)`, lần sau dùng trước.
- **Rationale**: Đạt SC-006 (≥ 95% tự ghép sau lần đầu); không tự sửa danh mục vật tư của app.

## R7. Tải file lên và giới hạn kích thước

- **Decision**: Trình duyệt dùng `jszip` đọc file nén (cả thư mục ~8,4 MB, chủ yếu là các phiên bản cũ),
  chỉ giữ file phiên bản mới nhất, dựng payload (~250 KB). File gốc tải thẳng lên bucket
  `tracking-imports` bằng Supabase Storage client. Server action chỉ nhận payload; đặt
  `serverActions.bodySizeLimit = '5mb'`.
- **Rationale**: Tránh giới hạn 1 MB mặc định của Server Actions, không phải đẩy 8 MB qua server.
- **Alternatives**: Giải nén trên server — tốn bộ nhớ, vượt giới hạn body.

## R8. Thông báo

- **Decision**: Mở rộng bảng `notifications` có sẵn (thêm `title`, `body`, `link`, `ref_table`, `ref_id`,
  `dedupe_key`). Sinh thông báo:
  - vượt khối lượng hợp đồng / ngoài hợp đồng / kết quả nạp: trong `tracking_import_apply`;
  - hợp đồng sắp hết hạn: hàm `ensure_expiry_notifications()` idempotent (khoá `dedupe_key`), gọi khi tải
    layout app (tối đa 1 lần/giờ/người nhờ kiểm tra `app_settings`), không cần cron;
  - chờ duyệt: `notify_step` hiện có, chỉ bổ sung tiêu đề/đường dẫn.
  Người nhận = người dùng đang hoạt động có quyền xem tương ứng và phạm vi công ty phù hợp, trừ người đã
  tắt loại đó trong `notification_prefs`.
- **Rationale**: Không thêm dịch vụ nền (nguyên tắc VI); trên NAS không chắc có `pg_cron`.
- **Alternatives**: `pg_cron` / Supabase scheduled function — có thể thêm sau nếu cần.

## R9. Khởi tạo từ `ncc_info`

- **Decision**: Mỗi `ncc_info_<NCC>.json` đề xuất: (a) điền các trường NCC đang trống (`address`,
  `tax_code`, `contact_name` = đại diện, `contract_no`); (b) tạo hợp đồng loại "Hợp đồng nguyên tắc" nếu
  chưa có hợp đồng cùng số, `signed_date = hop_dong.ngay_ky`, công ty áp dụng = các công ty xuất hiện
  trong tracking của NCC đó, `source = 'ncc_info'`. Trường `ghi_chu` của `ncc_info` hiện trong xem trước để
  người dùng tự quyết (ví dụ An Nam có hai ngày ký khác nhau).
- **Rationale**: Workspace yêu cầu không tự sửa số liệu nghi vấn; chỉ điền chỗ trống, có xác nhận.
