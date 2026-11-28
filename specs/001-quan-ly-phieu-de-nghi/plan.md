# Implementation Plan: Quản lý phiếu đề nghị vật tư

**Branch**: `claude/project-thread-i89h2r` (feature dir `001-quan-ly-phieu-de-nghi`) | **Date**: 2026-11-28 |
**Spec**: [spec.md](./spec.md)

**Input**: Feature specification from `/specs/001-quan-ly-phieu-de-nghi/spec.md`

## Summary

Web app quản lý phiếu đề nghị cấp vật tư dự án Long Phú 1 thay cho tab "Phiếu đề nghị" của artifact
hiện có và Lark Base: phiếu loại Thép / Khác có dòng vật tư chi tiết, số phiếu tự cấp không trùng,
quy trình duyệt nhiều bước do quản trị cấu hình, phân quyền dữ liệu theo công ty, 5 ngăn hồ sơ đính
kèm, liên kết đơn đặt hàng, xuất Excel đúng 2 mẫu của BDCC, nhập 296 phiếu cũ có đối soát.

Cách làm: Next.js App Router trên Vercel; Supabase cung cấp Postgres (RLS theo đơn vị, hàm duyệt
trong DB, trigger nhật ký), Auth và Storage; xuất Excel bằng cách sửa trực tiếp XML trong gói `.xlsx`
để giữ nguyên shape, comment, ô gộp và vùng in của mẫu (xem [research.md](./research.md) R1).

## Technical Context

**Language/Version**: TypeScript 5.x, Node.js 20 LTS; SQL (Postgres 15 của Supabase)

**Primary Dependencies**: Next.js 15 (App Router, Server Actions), React 19, `@supabase/supabase-js` +
`@supabase/ssr`, Tailwind CSS + shadcn/ui, `zod` (validate), `jszip` + `@xmldom/xmldom` (OOXML patcher),
`SheetJS`/`exceljs` chỉ để xuất **danh sách** (file mới, không theo mẫu)

**Storage**: Supabase Postgres (dữ liệu, RLS), Supabase Storage (file đính kèm, file mẫu Excel)

**Testing**: Vitest (unit), test SQL/pgTAP qua Supabase CLI local (RLS, hàm duyệt), Playwright (E2E,
viewport 360px và 1280px)

**Target Platform**: Trình duyệt hiện đại trên điện thoại và máy tính; server: Vercel (Node runtime)

**Project Type**: Web application (một app Next.js full-stack + thư mục `supabase/` cho DB)

**Performance Goals**: tìm kiếm trên 1.000 phiếu < 2 s (SC-004); xuất 1 phiếu Excel < 3 s

**Constraints**: không cuộn ngang ở 360px; file đính kèm ≤ 20 MB (cấu hình); không lưu khoá bí mật
trong repo; Excel xuất phải giữ nguyên mọi phần mẫu không được khai báo trong map

**Scale/Scope**: < 50 người dùng, < 5.000 phiếu trong vòng đời dự án, ~12 màn hình

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Nguyên tắc | Đáp ứng trong thiết kế | Kết quả |
|------------|------------------------|---------|
| I. Tiếng Việt & nghiệp vụ BDCC | Chuỗi UI tập trung `src/lib/i18n/vi.ts`; thuật ngữ theo mẫu phiếu; `dd/mm/yyyy` qua `vi-VN` | ✅ |
| II. Toàn vẹn dữ liệu & lịch sử | `UNIQUE` số phiếu + bộ đếm transaction; huỷ mềm; trigger `audit_log` bất biến; import upsert theo `legacy_id` + báo cáo đối soát | ✅ |
| III. Bảo toàn mẫu Excel | OOXML patcher chỉ sửa ô trong map, test byte-for-byte các phần còn lại; luôn tạo file mới | ✅ |
| IV. Cấu hình tách khỏi logic | Map ô `*.map.json`, danh mục công ty/hạng mục/quy trình trong DB, quản trị sửa trên UI | ✅ |
| V. Kiểm thử trước khi giao | Unit cho đánh số, cây↔kg, chuyển trạng thái, patcher; test SQL cho RLS; E2E luồng chính; lỗi có `code` + thông điệp tiếng Việt | ✅ |
| VI. Đơn giản, dùng trên điện thoại | Một app, không microservice; layout mobile-first; "Chờ tôi duyệt" và đổi trạng thái ≤ 3 chạm | ✅ |

Re-check sau Phase 1: data model, contracts và quickstart không thêm vi phạm. Một điểm cần theo dõi:
OOXML patcher là code tự viết (xem Complexity Tracking).

## Project Structure

### Documentation (this feature)

```text
specs/001-quan-ly-phieu-de-nghi/
├── plan.md              # File này
├── research.md          # Phase 0
├── data-model.md        # Phase 1
├── quickstart.md        # Phase 1
├── contracts/
│   ├── server-actions.md
│   └── excel-template-map.md
├── checklists/requirements.md
└── tasks.md             # Phase 2 (/speckit-tasks, chưa tạo)
```

### Source Code (repository root)

```text
src/
├── app/
│   ├── (auth)/dang-nhap/            # đăng nhập
│   ├── (app)/phieu/                 # danh sách, lọc, tìm
│   ├── (app)/phieu/moi/             # lập phiếu (Thép / Khác)
│   ├── (app)/phieu/[id]/            # chi tiết, duyệt, hồ sơ, nhật ký, đơn đặt hàng
│   ├── (app)/cho-duyet/             # "Chờ tôi duyệt"
│   ├── (app)/tong-quan/             # số liệu theo trạng thái/công ty
│   ├── (app)/quan-tri/              # người dùng, công ty, hạng mục, quy trình, mẫu Excel
│   └── api/requests/[id]/export.xlsx/route.ts, api/requests/export.xlsx/route.ts
├── components/                      # UI dùng chung (shadcn/ui)
├── lib/
│   ├── supabase/                    # client server/browser, types sinh từ DB
│   ├── domain/                      # numbering.ts, steel.ts, status.ts, validation (zod)
│   ├── excel/                       # ooxml/ (zip, sheet, insertRows, shift refs), fill-template.ts
│   ├── actions/                     # Server Actions theo contracts/server-actions.md
│   └── i18n/vi.ts
templates/excel/                     # mẫu gốc + mẫu sạch + *.map.json
supabase/
├── migrations/                      # bảng, enum, RLS, hàm approve_request/return_request, trigger audit
├── seed.sql                         # công ty, hạng mục, quy trình mặc định, user mẫu
└── tests/                           # test SQL (RLS, duyệt, đánh số)
scripts/
├── import-legacy.ts                 # nhập Lark + dữ liệu artifact
└── legacy/                          # psnap.json, pdn-export.json, hang-muc-map.json
tests/
├── unit/                            # Vitest
└── e2e/                             # Playwright
```

**Structure Decision**: Một app Next.js full-stack ở thư mục gốc (không tách frontend/backend) vì
Server Actions và Supabase đã đảm nhận phần backend; logic nghiệp vụ cần bảo đảm (duyệt, đánh số,
phân quyền) nằm trong Postgres để không phụ thuộc UI.

## Phân kỳ triển khai (gợi ý cho /speckit-tasks)

1. **Nền tảng**: khởi tạo Next.js, Supabase, migrations danh mục + người dùng + RLS, đăng nhập.
2. **US1** lập/tra cứu phiếu (Thép + Khác, đánh số, cây↔kg).
3. **US2** quy trình duyệt cấu hình được + nhật ký + "Chờ tôi duyệt".
4. **US3** nhập dữ liệu cũ + báo cáo đối soát (cần người dùng xác nhận bảng ánh xạ hạng mục).
5. **US4** hồ sơ đính kèm; **US5** đơn đặt hàng.
6. **US6** chuẩn bị mẫu sạch (người dùng duyệt) → OOXML patcher → xuất phiếu + danh sách.
7. Triển khai Vercel + Supabase project thật (cần người dùng tạo tài khoản và cấp khoá).

## Phụ thuộc từ người dùng

- Tạo Supabase project và Vercel project, cấp biến môi trường (không gửi khoá qua chat công khai).
- Duyệt bản "mẫu sạch" của 2 file Excel (mẫu Thép đã được sửa `#REF!` ngày 2026-11-28).
- Xác nhận bảng ánh xạ hạng mục và danh sách người dùng/người duyệt ban đầu.
- Export collection `pdn` từ artifact hiện có (phiếu thêm/sửa trên web sau 12/10/2026).

## Complexity Tracking

| Violation | Why Needed | Simpler Alternative Rejected Because |
|-----------|------------|-------------------------------------|
| Tự viết OOXML patcher (chèn dòng, dịch tham chiếu) | Giữ shape gạch chân, comment, vùng in của mẫu (nguyên tắc III) | openpyxl/ExcelJS làm mất drawing shape; thư viện sửa XML có sẵn không dịch anchor khi chèn dòng |
| Logic duyệt trong hàm Postgres | Bảo đảm quyền và nhật ký trong một transaction | Kiểm tra ở API dễ sót, và RLS vẫn cần cho đọc dữ liệu |
