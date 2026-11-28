---
description: "Task list for Quản lý phiếu đề nghị vật tư"
---

# Tasks: Quản lý phiếu đề nghị vật tư

**Input**: Design documents from `/specs/001-quan-ly-phieu-de-nghi/`

**Prerequisites**: plan.md, spec.md, research.md, data-model.md, contracts/, quickstart.md

**Tests**: Bắt buộc theo constitution nguyên tắc V (unit cho đánh số, cây↔kg, trạng thái, OOXML
patcher; test SQL cho RLS và hàm duyệt; E2E luồng chính).

**Organization**: Theo user story của spec.md. Đường dẫn theo cấu trúc một app Next.js ở thư mục gốc
(plan.md → Project Structure).

## Format: `[ID] [P?] [Story] Description`

- **[P]**: chạy song song được (khác file, không phụ thuộc việc chưa xong)
- **[Story]**: US1…US6 theo spec.md

---

## Phase 1: Setup

- [x] T001 Khởi tạo Next.js 15 + TypeScript strict + Tailwind ở thư mục gốc: `package.json`, `tsconfig.json`, `next.config.ts`, `src/app/layout.tsx` (lang="vi", font Be Vietnam Pro)
- [x] T002 [P] Cấu hình ESLint + Prettier trong `eslint.config.mjs`, `.prettierrc`
- [ ] T003 [P] Cấu hình Vitest trong `vitest.config.ts` và Playwright trong `playwright.config.ts` (viewport 360 và 1280, trace off)
- [x] T004 [P] Khởi tạo Supabase CLI: `supabase/config.toml`, `.env.example` (không chứa khoá thật), cập nhật `.gitignore`
- [x] T005 [P] Tạo `src/lib/i18n/vi.ts` (chuỗi giao diện, tên trạng thái, tên 5 ngăn hồ sơ) và `src/lib/format.ts` (ngày `dd/mm/yyyy`, số `vi-VN`)

---

## Phase 2: Foundational

**⚠️ Phải xong trước mọi user story**

- [x] T006 Migration danh mục trong `supabase/migrations/0001_catalog.sql`: bảng units, companies, work_items, materials, suppliers theo data-model.md (`units.sees_all_companies`, `companies.code`, `companies.number_suffix`, `companies.number_aliases`, `companies.number_format`, `companies.reset_yearly`, `work_items.aliases`, `materials.is_steel`, `materials.steel_length_m`, `materials.steel_unit_weight`)
- [x] T007 Migration người dùng & RLS trong `supabase/migrations/0002_profiles_rls.sql`: bảng profiles (`profiles.unit_id`, `profiles.roles` theo data-model.md), hàm `auth_unit()`, `auth_company()`, `auth_sees_all()`, `has_role()`, trigger tạo profile khi đăng ký
- [x] T008 Migration phiếu trong `supabase/migrations/0003_requests.sql`: enum `request_status`, `form_type`; bảng requests, request_lines, request_counters theo data-model.md (`requests.form_type`, `requests.status`, `requests.legacy_id` unique, ràng buộc `UNIQUE(company_id, request_no_seq)`, `request_lines.qty_approved ≤ qty_requested`, cột sinh `request_lines.kg_requested`, `request_lines.kg_approved`)
- [x] T009 Migration nhật ký trong `supabase/migrations/0004_audit.sql`: bảng audit_log (`audit_log.old`, `audit_log.new`), trigger ghi cho requests/request_lines, policy chặn UPDATE/DELETE
- [x] T010 Policy RLS cho requests/request_lines trong `supabase/migrations/0005_requests_rls.sql` (FR-022: cùng công ty, hoặc `auth_sees_all()`, hoặc là người duyệt bước hiện tại)
- [x] T011 [P] Seed `supabase/seed.sql`: 3 công ty (TV/TV, VD/BĐVĐ, MT/BĐMT), đơn vị BĐH + phòng TCT, hạng mục chuẩn, 6 user mẫu theo quickstart.md
- [x] T012 [P] Supabase client server/browser + middleware phiên trong `src/lib/supabase/server.ts`, `src/lib/supabase/client.ts`, `src/middleware.ts`
- [x] T013 Trang đăng nhập `src/app/(auth)/dang-nhap/page.tsx` và layout có điều hướng `src/app/(app)/layout.tsx` (mobile-first)
- [x] T014 [P] Kiểu lỗi chung `{ ok:false, code, message }` trong `src/lib/actions/result.ts`
- [x] T015 Test SQL RLS trong `supabase/tests/rls_requests.test.sql`: user VD không đọc được phiếu TV; user BĐH đọc được tất cả (SC-009)

**Checkpoint**: đăng nhập được, dữ liệu phân quyền theo công ty.

---

## Phase 3: User Story 1 - Lập và tra cứu phiếu (P1) 🎯 MVP

**Goal**: lập phiếu Thép/Khác có dòng vật tư, số phiếu tự cấp, tìm/lọc.

**Independent Test**: kịch bản 1, 2, 6 trong quickstart.md.

### Tests

- [x] T016 [P] [US1] Unit test đánh số trong `tests/unit/numbering.test.ts` (định dạng `{n}/{suffix}`, chuẩn hoá `"127/ TV"` → `127/TV`, alias `BĐTV`)
- [x] T017 [P] [US1] Unit test quy đổi thép trong `tests/unit/steel.test.ts` (180 cây × 11,7 × 1,58 = 3.327 kg; làm tròn đến kg)
- [x] T018 [P] [US1] Test SQL `next_request_no` đồng thời trong `supabase/tests/numbering.test.sql`

### Implementation

- [x] T019 [P] [US1] `src/lib/domain/numbering.ts`: format/parse/normalize số phiếu theo `companies.number_format`, `companies.number_aliases` (data-model.md)
- [x] T020 [P] [US1] `src/lib/domain/steel.ts`: `kgFromBars(bars, lengthM, unitWeight)` theo `request_lines.kg_requested` (data-model.md)
- [x] T021 [P] [US1] Schema zod phiếu + dòng trong `src/lib/domain/request-schema.ts` theo `requests.*`, `request_lines.*` (data-model.md); cảnh báo (không chặn) khi `expected_date < request_date`
- [x] T022 [US1] Hàm Postgres `next_request_no(company_id)` trong `supabase/migrations/0006_numbering.sql` dùng `request_counters` (research R4)
- [x] T023 [US1] Server Actions `createRequest`, `updateRequest`, `suggestRequestNo`, `cancelRequest`, `listRequests`, `getRequest` trong `src/lib/actions/requests.ts` theo contracts/server-actions.md
- [x] T024 [US1] Form lập phiếu `src/app/(app)/phieu/moi/page.tsx` + `src/components/request-form/*` (chọn loại Thép/Khác, dòng vật tư thêm/xoá, chọn từ danh mục tự điền đơn vị/đơn trọng, lưu nháp cục bộ khi mất mạng)
- [x] T025 [US1] Danh sách + tìm + lọc (công ty, trạng thái, hạng mục, tháng, có/không file) `src/app/(app)/phieu/page.tsx`
- [x] T026 [US1] Trang chi tiết phiếu `src/app/(app)/phieu/[id]/page.tsx` (thông tin, dòng, nhật ký)
- [ ] T027 [US1] E2E `tests/e2e/us1-lap-phieu.spec.ts` (kịch bản 1, 6 ở 360px)

**Checkpoint**: US1 dùng được độc lập.

---

## Phase 4: User Story 2 - Duyệt phiếu cấu hình được (P1)

**Goal**: quy trình nhiều bước do quản trị cấu hình, sửa số Duyệt, trả lại, nhật ký.

**Independent Test**: kịch bản 3, 4 trong quickstart.md.

### Tests

- [x] T028 [P] [US2] Test SQL `approve_request` / `return_request` trong `supabase/tests/approval.test.sql` (sai người duyệt → lỗi `NOT_ASSIGNEE`; Duyệt > Yêu cầu → `QTY_EXCEEDS_REQUESTED`; bước cuối → `approved`; quy trình mới không ảnh hưởng phiếu đang duyệt)
- [ ] T029 [P] [US2] Unit test chọn quy trình cụ thể nhất trong `tests/unit/workflow-select.test.ts`

### Implementation

- [x] T030 [US2] Migration `supabase/migrations/0007_approval.sql`: approval_workflows, approval_steps, approval_actions, step_delegations, notifications theo data-model.md (`approval_workflows.version`, `approval_steps.can_edit_approved_qty`, `approval_steps.comment_only`, `approval_steps.signature_cell_key`, `approval_actions.action`)
- [x] T031 [US2] Hàm `submit_request`, `approve_request`, `return_request`, `comment_request` (SECURITY DEFINER, một transaction, ghi audit_log) trong `supabase/migrations/0008_approval_fns.sql`, cập nhật `requests.status`, `requests.current_step_order`, `requests.workflow_version_id`
- [x] T032 [US2] Seed quy trình mặc định 5 bước trong `supabase/seed.sql`
- [ ] T033 [P] [US2] `src/lib/domain/workflow.ts`: chọn quy trình (company+form_type → company → form_type → mặc định)
- [x] T034 [US2] Server Actions `submitRequest`, `approveStep`, `returnRequest`, `commentStep`, `listMyPending` trong `src/lib/actions/approval.ts`
- [x] T035 [US2] UI duyệt trên `src/app/(app)/phieu/[id]/approval-panel.tsx` (sửa cột Duyệt khi bước cho phép) và trang `src/app/(app)/cho-duyet/page.tsx` + badge realtime
- [x] T036 [US2] Trang quản trị quy trình `src/app/(app)/quan-tri/quy-trinh/page.tsx` (thêm/sắp xếp bước, gán người/vai trò, lưu thành phiên bản mới)
- [ ] T037 [US2] E2E `tests/e2e/us2-duyet.spec.ts`

---

## Phase 5: User Story 3 - Nhập 296 phiếu cũ (P1)

**Goal**: nhập dữ liệu Lark + artifact, chuẩn hoá, đối soát, chạy lại không trùng.

**Independent Test**: `pnpm import:legacy --dry-run` báo 296 (TV 140, VD 132, MT 24).

- [x] T038 [P] [US3] Trích `PSNAP`, `LARKF` từ artifact vào `scripts/legacy/psnap.json`, `scripts/legacy/larkf.json`
- [ ] T039 [P] [US3] Bảng ánh xạ hạng mục đề xuất `scripts/legacy/hang-muc-map.json` (chờ người dùng xác nhận)
- [x] T040 [US3] Unit test chuẩn hoá & suy trạng thái trong `tests/unit/legacy-transform.test.ts`
- [x] T041 [US3] `scripts/legacy/transform.ts`: map bản ghi cũ → `requests` (`requests.legacy_id`, `requests.legacy_no`) + 1 dòng `request_lines.free_text`, trạng thái `delivered`/`approved` (research R6)
- [x] T042 [US3] `scripts/import-legacy.ts`: upsert theo `legacy_id`, `--dry-run`/`--apply`, báo cáo đối soát Markdown + CSV vào `scripts/legacy/out/`

---

## Phase 6: User Story 4 - Hồ sơ đính kèm (P2)

- [ ] T043 [US4] Migration `supabase/migrations/0009_attachments.sql`: bảng attachments (`attachments.slot`, `attachments.source`, `attachments.removed_at` theo data-model.md), bucket `attachments` + policy như requests
- [ ] T044 [US4] Server Actions `uploadAttachment`, `removeAttachment`, `getAttachmentUrl` trong `src/lib/actions/attachments.ts` (giới hạn dung lượng cấu hình, mặc định 20 MB)
- [ ] T045 [US4] UI 5 ngăn + xem trước PDF/ảnh `src/app/(app)/phieu/[id]/attachments.tsx`
- [ ] T046 [US4] E2E `tests/e2e/us4-dinh-kem.spec.ts` (kịch bản 8)

---

## Phase 7: User Story 5 - Đơn đặt hàng (P2)

- [ ] T047 [US5] Migration `supabase/migrations/0010_purchase_orders.sql`: purchase_orders, purchase_order_lines (`purchase_order_lines.qty_ordered`, `purchase_order_lines.qty_received` theo data-model.md), view `request_line_progress`, trigger cập nhật `requests.status` → `ordered` / `delivered` (FR-008)
- [ ] T048 [US5] Server Actions `createPurchaseOrder`, `receivePurchaseOrder` trong `src/lib/actions/purchase-orders.ts` (cảnh báo vượt số duyệt)
- [ ] T049 [US5] UI đơn đặt hàng trên trang phiếu `src/app/(app)/phieu/[id]/orders.tsx`
- [ ] T050 [US5] Test SQL trigger trạng thái trong `supabase/tests/po_status.test.sql`

---

## Phase 8: User Story 6 - Xuất Excel (P3)

**Independent Test**: kịch bản 7 trong quickstart.md; test so sánh zip byte-for-byte.

### Tests

- [x] T051 [P] [US6] Unit test OOXML patcher trong `tests/unit/ooxml.test.ts`: ghi ô (số, chuỗi, ngày), giữ công thức, chèn dòng dịch `row/c`, `mergeCell`, công thức, anchor drawing, print area; các phần zip khác giống byte-for-byte
- [x] T052 [P] [US6] Unit test điền mẫu thật trong `tests/unit/fill-template.test.ts` cho cả 2 mẫu (5 dòng và 15 dòng)

### Implementation

- [x] T053 [P] [US6] `src/lib/excel/ooxml/package.ts`: mở/ghi zip, đọc sheet theo tên, bỏ `calcChain`, bật `fullCalcOnLoad` (research R1)
- [x] T054 [P] [US6] `src/lib/excel/ooxml/cells.ts`: đọc/ghi ô (inline string, số, ngày serial), giữ style `s`
- [x] T055 [US6] `src/lib/excel/ooxml/insert-rows.ts`: chèn n dòng sao chép dòng mẫu, dịch tham chiếu, kéo dài ô gộp dọc của khối dòng
- [x] T056 [US6] Bản đồ ô `templates/excel/thep.map.json`, `templates/excel/khac.map.json` theo contracts/excel-template-map.md + loader có kiểm tra trong `src/lib/excel/template-map.ts`
- [x] T057 [US6] `src/lib/excel/fill-template.ts`: điền header, dòng, chữ ký từ phiếu + lượt duyệt
- [ ] T058 [US6] Route `src/app/api/requests/[id]/export.xlsx/route.ts` và xuất danh sách `src/app/api/requests/export.xlsx/route.ts`
- [x] T059 [US6] Tạo "mẫu sạch" `templates/excel/thep.clean.xlsx`, `templates/excel/khac.clean.xlsx` bằng `scripts/clean-templates.ts` (xoá dữ liệu mẫu, bỏ defined name rác) — người dùng duyệt

---

## Phase 9: Polish

- [x] T060 [P] Trang tổng quan `src/app/(app)/tong-quan/page.tsx` (FR-013)
- [ ] T061 [P] Quản trị người dùng, công ty, hạng mục, vật tư, NCC `src/app/(app)/quan-tri/*` (FR-005, FR-023)
- [ ] T062 [P] README tiếng Việt: cài đặt, triển khai Vercel + Supabase
- [ ] T063 Chạy toàn bộ quickstart.md

---

## Ghi chú tiến độ (2026-11-28)

- Đợt 1 xong phần không cần tài khoản cloud: khung app build được, migrations + hàm duyệt + RLS có test SQL
  (`pnpm test:db` chạy trên Postgres thường), logic số phiếu/thép, xuất Excel 2 mẫu (`pnpm test`).
- Migrations dùng tên `supabase/migrations/2026112800000N_*.sql` thay cho `000N_*.sql` (quy ước Supabase CLI).
- Quy trình duyệt và hàm duyệt (T030–T032) làm luôn trong đợt 1 vì nằm hoàn toàn trong DB.
- T003: mới có Vitest, Playwright cấu hình khi làm UI.
- Đợt 2: lập/sửa phiếu qua RPC `save_request` (migration 8), danh sách có lọc, chi tiết, duyệt/trả lại/huỷ,
  "Chờ tôi duyệt" (chưa có badge realtime), Tổng quan, xuất Excel 1 phiếu (T058 còn phần xuất danh sách).
  Server Actions gom vào `src/lib/actions/requests.ts` thay vì tách `approval.ts`. Chọn quy trình nằm trong
  hàm SQL `pick_workflow` nên T033 không cần file TS riêng.
- Đợt 3: quản trị người dùng (tạo tài khoản qua hàm SQL `admin_create_user`, không cần khoá service_role trên
  Vercel), công ty, đơn vị, hạng mục, vật tư, quy trình duyệt (T036). T061 còn thiếu NCC (làm cùng US5).
- Đợt 4: nhập phiếu cũ sinh file SQL (`pnpm import:legacy` → `scripts/legacy/out/import-legacy.sql`) chạy trong
  SQL Editor, không cần khoá service_role. Gồm 296 phiếu Lark + 69 phiếu thêm trên web artifact (đọc collection
  `pdn` của artifact). Dữ liệu cũ không commit vì repo công khai (`.gitignore`); bản gốc lưu ở project files.
  T039 chờ người dùng xác nhận bảng ghép. File đính kèm cũ (LARKF, file tải lên web) để làm cùng US4.
- 2026-11-28 người dùng yêu cầu: nút trên trang phiếu đổi thành **Xuất PDF** (`/api/requests/[id]/phieu.pdf`,
  pdfmake + font Liberation Serif trong `assets/`), ô ký của bước đã duyệt có dấu "ĐÃ DUYỆT" + ngày (+ ý kiến).
  Route Excel vẫn giữ; mẫu Excel dùng bản sạch `*.clean.xlsx` (T059, `scripts/clean-templates.ts`).

## Dependencies & Execution Order

- Setup → Foundational → US1 → (US2, US3, US4 song song) → US5 (cần US2: phiếu Đã duyệt) → Polish.
- US6: phần OOXML (T051–T057) **độc lập**, làm song song từ sau Setup; route T058 cần US1.
- US3 cần người dùng xác nhận T039 trước khi `--apply`.

## Parallel Example: US6 + US1

```text
T053, T054 (ooxml) song song với T019, T020, T021 (domain US1)
```

## Implementation Strategy

1. **Đợt 1 (không cần tài khoản cloud)**: Setup, migrations + test SQL local, domain US1, OOXML patcher + điền 2 mẫu thật. Kiểm chứng được bằng test.
2. **Đợt 2**: UI US1 + US2 → demo MVP trên Supabase/Vercel của người dùng.
3. **Đợt 3**: US3 nhập dữ liệu, US4, US5, Polish.
