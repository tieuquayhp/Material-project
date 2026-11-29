# Quickstart / kiểm tra 002

## Chuẩn bị

```bash
pnpm install
cp .env.example .env.local        # URL + anon key Supabase dev
supabase start                    # Postgres local cho test:db
supabase db reset                 # chạy toàn bộ migrations kể cả 20261129000020–23
pnpm dev
```

Fixture: `tests/unit/tracking/fixtures/` là bản rút gọn từ dữ liệu thật (TV v72, VĐ v74 có 2 dòng trùng
khoá và dòng ngày trống, MT v25, lan_cap v26, 2 file `ncc_info`, 2 file `danh_muc`), không chứa file
`.bak_*`. Tạo thêm `fixtures/Du lieu luy ke.zip` gồm cả phiên bản cũ (v70, v71) để kiểm tra chọn phiên bản.

## Kiểm tra tự động

```bash
pnpm test        # csv, versions, build-payload
pnpm test:db     # tracking_import, contracts, volume_dashboard, notifications
pnpm typecheck
pnpm test:e2e    # nạp file + dashboard ở 360px và 1280px
```

## Kịch bản thủ công (khớp spec)

| # | Làm | Kết quả mong đợi | Spec |
|---|-----|------------------|------|
| 1 | Quản trị → Nạp tracking → chọn `Du lieu luy ke.zip` | Xem trước ghi rõ đã chọn TV v72, VD v74, MT v25, lan_cap v26; chưa ghi dữ liệu | US1-1, FR-001a |
| 2 | Ghép các mã NCC chưa khớp, xác nhận | Số dòng báo nợ và lần cấp khớp file; `material_baselines` có `source = tracking #…` | US1, FR-006 |
| 3 | Nạp lại đúng file đó | Toàn bộ "Không đổi", không có thông báo mới | SC-003 |
| 4 | Sửa fixture: bỏ 1 lần cấp, thêm 1 đợt mới → nạp | 1 lần cấp "Không còn trong tracking", các dòng đợt mới "Thêm mới" | US1-3 |
| 5 | Tạo HĐ nguyên tắc cho NCC có tracking, khối lượng nhỏ hơn lũy kế | Dashboard tô đỏ; người có quyền xem công ty đó nhận thông báo "Vượt khối lượng hợp đồng" | US3-2, US4-1 |
| 6 | Đăng nhập người chỉ xem Viễn Đông | Dashboard chỉ có số liệu VĐ | US3-3 |
| 7 | Đặt `valid_to` = hôm nay + 10 ngày, mở lại app | Một thông báo "Sắp hết hạn"; mở lại lần nữa không sinh thêm | US4-2 |
| 8 | Mở một phiếu đề nghị nháp có vật tư đã có trong tracking | Cột lũy kế = lũy kế tracking + phiếu duyệt sau ngày lập HSBN cuối | FR-006 |
| 9 | Nạp file có cột thiếu `so_dot` | Báo `TRACKING_BAD_COLUMNS` nêu tên file, không có gì được ghi | Edge case |

## Ghi chú vận hành

- File tracking gốc trên OneDrive không bao giờ bị sửa; app chỉ đọc bản tải lên.
- Chức năng nạp JSON lũy kế cũ (`Quản trị → Lũy kế`) vẫn hoạt động; sau khi dùng nạp tracking, không cần
  dùng nữa.
