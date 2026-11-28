# Quickstart: kiểm chứng tính năng Phiếu đề nghị

Hướng dẫn chạy và kiểm tra end-to-end. Chi tiết dữ liệu: [data-model.md](./data-model.md);
hợp đồng: [contracts/](./contracts/).

## Chuẩn bị

- Node 20+, pnpm 9+, Docker (cho Supabase local), Supabase CLI.
- `cp .env.example .env.local` rồi điền `NEXT_PUBLIC_SUPABASE_URL`, `NEXT_PUBLIC_SUPABASE_ANON_KEY`,
  `SUPABASE_SERVICE_ROLE_KEY` (chỉ dùng cho script nhập dữ liệu, không commit).

```bash
pnpm install
supabase start              # Postgres + Auth + Storage local
supabase db reset           # chạy migrations + seed (3 công ty, hạng mục, quy trình mặc định, 6 user mẫu)
pnpm dev                    # http://localhost:3000
```

User mẫu (mật khẩu trong `supabase/seed.sql`): `lap.tv@`, `lap.vd@`, `cht.tv@`, `bdh@`, `xaylap@`, `admin@`.

## Kịch bản kiểm chứng

| # | Bước | Kết quả mong đợi | Liên quan |
|---|------|------------------|-----------|
| 1 | Đăng nhập `lap.tv`, tạo phiếu Khác 3 dòng | Số phiếu đề xuất `1/TV`, lưu ở Nháp | US1, FR-004 |
| 2 | Hai tab cùng lưu phiếu TV | Hai số khác nhau | Edge case |
| 3 | Gửi duyệt; đăng nhập `cht.tv`, sửa Duyệt dòng 1, duyệt | Phiếu sang bước 2, nhật ký ghi số cũ → mới | US2 |
| 4 | `bdh` trả lại với lý do | Phiếu về Nháp, lý do hiển thị | US2 |
| 5 | Đăng nhập `lap.vd`, tìm số phiếu TV | Không thấy | FR-022, SC-009 |
| 6 | Tạo phiếu Thép D16: 180 cây, 11.7 m, 1.58 kg/m | Kg yêu cầu = 3.327 kg (180 × 11,7 × 1,58, làm tròn) | FR-003a |
| 7 | Xuất phiếu Khác 15 dòng | Mở được bằng Excel, 2 dòng chèn thêm, gạch chân tiêu đề còn, vùng in đúng | US6 |
| 8 | Tải PDF vào ngăn "Phiếu đề nghị" trên viewport 360px | Xem trước được | US4 |
| 9 | Tạo 2 đơn đặt hàng 6 + 5 cho dòng duyệt 10 | Cảnh báo vượt, cần xác nhận | US5 |

## Test tự động

```bash
pnpm test               # Vitest: unit (đánh số, cây↔kg, OOXML patcher, map mẫu)
pnpm test:db            # test SQL: RLS theo công ty, approve_request/return_request
pnpm test:e2e --trace off   # Playwright: kịch bản 1, 3, 5, 7 ở 360px và 1280px
```

Test Excel: so sánh zip đầu ra với mẫu; mọi phần ngoài `sheet1.xml`, `sharedStrings.xml`,
`workbook.xml`, `drawing1.xml`, `vmlDrawing1.vml`, `comments1.xml` phải giống byte-for-byte.

## Nhập dữ liệu cũ

```bash
pnpm import:legacy --source scripts/legacy/psnap.json --overrides scripts/legacy/pdn-export.json --dry-run
pnpm import:legacy ... --apply
```

Mong đợi: báo cáo ghi 296 phiếu (TV 140, VD 132, MT 24) ở nguồn và đích; chạy `--apply` lần 2 không
thêm phiếu nào (SC-002, FR-018).
