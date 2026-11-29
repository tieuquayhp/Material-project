# Implementation Plan: Hợp đồng NCC, lũy kế cấp hàng từ tracking, dashboard khối lượng & thông báo

**Branch**: `002-hop-dong-luy-ke-cap-hang` (theo quy ước repo, PR có thể dùng nhánh `claude/...`) |
**Date**: 2026-11-29 | **Spec**: [spec.md](./spec.md)

**Input**: Feature specification from `/specs/002-hop-dong-luy-ke-cap-hang/spec.md`

## Summary

Bổ sung vào app "Quản lý văn phòng dự án" (Next.js 15 + Supabase, spec 001) bốn phần:

1. **Nạp tracking**: người dùng tải lên file nén thư mục `Du lieu luy ke` (hoặc nhiều file rời).
   Trình duyệt giải nén, chọn phiên bản `_vNN` mới nhất của từng loại, chuẩn hoá thành một payload JSON.
   Server ghi payload vào bảng tạm (staging), hàm SQL so sánh với dữ liệu đang có và trả về bản xem
   trước. Người dùng xác nhận thì một hàm SQL khác áp dụng toàn bộ trong một transaction.
2. **Hợp đồng NCC**: bảng hợp đồng / phụ lục / dòng vật tư (không có đơn giá), file scan, gắn với đơn
   đặt hàng, khởi tạo từ `ncc_info_*.json`.
3. **Dashboard khối lượng**: một view SQL tổng hợp NCC × công ty × vật tư (lũy kế cấp và giá trị từ
   tracking, đã đặt từ đơn đặt hàng, khối lượng hợp đồng), có lọc RLS theo công ty.
4. **Thông báo**: mở rộng bảng `notifications` đã có (đang dùng cho "chờ duyệt" qua `notify_step`),
   thêm biểu tượng chuông, trang danh sách, cài đặt bật/tắt theo loại.

Điểm nối với phần đã có: sau mỗi lần áp dụng tracking, hệ thống **dựng lại `material_baselines`** từ dữ
liệu báo nợ mới nhất. Nhờ vậy cột lũy kế trên phiếu đề nghị (`_request_cumulative`) dùng số liệu mới mà
không phải sửa logic hiện có (xem [research.md](./research.md) R4).

## Technical Context

**Language/Version**: TypeScript 5.x, Node.js 20+; SQL (Postgres 15 của Supabase)

**Primary Dependencies**: sẵn có: Next.js 15 (App Router, Server Actions), React 19, `@supabase/ssr`,
`@supabase/supabase-js`, `zod`, `jszip` (đã có, dùng thêm ở trình duyệt để giải nén), `exceljs` (xuất
danh sách), Tailwind 4. **Không thêm thư viện mới**: trình đọc CSV tự viết (~60 dòng, có test), vì
file tracking là CSV UTF-8 có BOM, dấu phẩy, ngoặc kép chuẩn RFC 4180 (research R2)

**Storage**: Supabase Postgres (bảng mới, RLS); Supabase Storage: bucket `contract-files` (file scan hợp
đồng), bucket `tracking-imports` (file gốc đã nạp)

**Testing**: Vitest (đọc CSV, chọn phiên bản, dựng payload, ghép tên); test SQL qua `pnpm test:db`
(preview/apply idempotent, đánh dấu "không còn trong tracking", dựng lại baseline, RLS hợp đồng và
dashboard, người nhận thông báo); Playwright (nạp file, dashboard ở 360px)

**Target Platform**: trình duyệt điện thoại và máy tính; server Node chạy Next.js (bản đang chạy tại
`longphu1.bdccgroup.com`)

**Project Type**: Web application, một app Next.js full-stack + thư mục `supabase/`

**Performance Goals**: xem trước một lần nạp đầy đủ (~1.000 dòng báo nợ + ~250 lần cấp + ~35 NCC) < 30 s
(SC-001), mục tiêu thực tế < 5 s; dashboard < 2 s với bộ lọc

**Constraints**: chỉ đọc file tracking, không bao giờ ghi ngược; không cuộn ngang ở 360px; payload gửi
server < 5 MB (đặt `serverActions.bodySizeLimit`), file gốc tải thẳng từ trình duyệt lên Storage

**Scale/Scope**: ~35 NCC, 3 công ty, ~1.000 dòng báo nợ/lần nạp, nạp khoảng 1–3 lần/tuần; ~6 màn hình mới

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Nguyên tắc | Đáp ứng trong thiết kế | Kết quả |
|------------|------------------------|---------|
| I. Tiếng Việt & nghiệp vụ BDCC | Màn hình, thông báo lỗi, tên cột xuất file tiếng Việt có dấu; thuật ngữ đợt / lần cấp / báo nợ / TV-VĐ-MT theo tracking; `dd/mm/yyyy` | ✅ |
| II. Toàn vẹn dữ liệu & lịch sử | Nạp qua staging + xem trước + một transaction; khoá nhận diện chống trùng; lần cấp/dòng báo nợ biến mất chỉ đánh dấu `removed`; hợp đồng huỷ mềm; trigger `audit_row` cho bảng hợp đồng; lưu file gốc + bảng `tracking_imports` để đối soát số dòng trước/sau | ✅ |
| III. Bảo toàn mẫu biểu Excel | Không xuất theo mẫu mới; xuất danh sách dashboard là file mới (exceljs); không đụng mẫu PĐN | ✅ |
| IV. Cấu hình tách khỏi logic | Ánh xạ cột tracking khai báo một chỗ (`src/lib/tracking/schema.ts`); số ngày "sắp hết hạn" trong bảng `app_settings`; ghép mã NCC / tên vật tư lưu trong bảng, sửa trên UI | ✅ |
| V. Kiểm thử trước khi giao | Unit cho CSV, chọn phiên bản, payload; test SQL cho preview/apply/baseline/RLS/thông báo; lỗi file có mã + thông điệp tiếng Việt; dữ liệu thật (2 dòng trùng ở VĐ, ngày trống) làm fixture | ✅ |
| VI. Đơn giản, dùng trên điện thoại | Không thêm dịch vụ nền; thông báo hết hạn sinh "lười" khi mở app (không cần cron); dashboard dạng thẻ trên điện thoại; xem số còn lại của một vật tư ≤ 3 chạm | ✅ |

Re-check sau Phase 1: không phát sinh vi phạm. Hai điểm theo dõi được ghi ở Complexity Tracking.

## Project Structure

### Documentation (this feature)

```text
specs/002-hop-dong-luy-ke-cap-hang/
├── plan.md              # File này
├── research.md          # Phase 0
├── data-model.md        # Phase 1
├── quickstart.md        # Phase 1
├── contracts/
│   ├── tracking-import.md   # định dạng file nguồn → payload → kết quả xem trước
│   └── server-actions.md    # server action + hàm RPC mới
├── checklists/requirements.md
└── tasks.md             # Phase 2 (/speckit-tasks, chưa tạo)
```

### Source Code (repository root)

```text
supabase/migrations/
├── 20261129000020_contracts.sql            # hợp đồng, dòng vật tư, file scan, gắn ĐĐH, quyền contracts.*
├── 20261129000021_tracking_import.sql      # tracking_imports, staging, bảng dữ liệu, bảng ghép, preview/apply
├── 20261129000022_volume_dashboard.sql     # view tổng hợp + hàm lọc theo quyền
└── 20261129000023_notifications_v2.sql     # mở rộng notifications, prefs, app_settings, sinh thông báo
supabase/tests/
├── tracking_import.test.sql
├── contracts.test.sql
├── volume_dashboard.test.sql
└── notifications.test.sql

src/lib/tracking/
├── csv.ts               # đọc CSV RFC 4180 (BOM, ngoặc kép, xuống dòng trong ô)
├── versions.ts          # nhận diện loại file + chọn _vNN lớn nhất
├── schema.ts            # khai báo cột từng loại file (zod), chuẩn hoá số/ngày
├── build-payload.ts     # file → TrackingPayload
└── types.ts
src/lib/actions/
├── tracking.ts          # previewTrackingImport, applyTrackingImport, mapping actions
├── contracts.ts         # CRUD hợp đồng, file scan, gắn ĐĐH
└── notifications.ts     # đánh dấu đã đọc, cài đặt
src/app/(app)/
├── hop-dong/            # danh sách, moi, [id], [id]/sua
├── khoi-luong/          # dashboard + chi tiết
├── thong-bao/           # danh sách + cài đặt
└── quan-tri/nap-tracking/  # tải lên, xem trước, xác nhận, lịch sử, ghép tên
src/components/
├── notification-bell.tsx
├── tracking-import/     # dropzone, preview tables, mapping editor
└── contract-form.tsx
tests/unit/tracking/     # csv, versions, build-payload (fixture rút gọn từ dữ liệu thật)
```

**Structure Decision**: giữ nguyên cấu trúc một app Next.js của spec 001; logic nghiệp vụ nặng (so sánh,
áp dụng, dựng baseline, sinh thông báo) đặt trong hàm SQL `security definer` giống cách repo đang làm với
duyệt phiếu và lũy kế, để chạy trong một transaction và kiểm thử được bằng `pnpm test:db`.

## Complexity Tracking

| Điểm cần theo dõi | Vì sao cần | Phương án đơn giản hơn bị loại vì |
|-------------------|------------|-----------------------------------|
| Trình đọc CSV tự viết | Tránh thêm thư viện cho một định dạng cố định | Thêm `papaparse` ổn nhưng là phụ thuộc mới cho ~60 dòng code; nếu gặp ca khó sẽ đổi sang thư viện |
| Logic so sánh/áp dụng trong SQL (plpgsql) | Cần một transaction, RLS và test SQL như phần duyệt phiếu | Làm ở TypeScript phải gọi nhiều lệnh, khó bảo đảm "ghi trọn vẹn hoặc không ghi gì" |
