# Tasks: Hợp đồng NCC, lũy kế cấp hàng từ tracking, dashboard khối lượng & thông báo

**Input**: Design documents from `/specs/002-hop-dong-luy-ke-cap-hang/`
**Prerequisites**: plan.md, spec.md, research.md, data-model.md, contracts/, quickstart.md

**Tests**: BẮT BUỘC theo constitution nguyên tắc V (unit cho logic đọc/chọn/so sánh, test SQL cho RLS và
hàm nghiệp vụ, E2E luồng chính). Viết test trước, chạy thấy đỏ rồi mới làm.

**Quy ước repo**: mỗi migration `supabase/migrations/2026112900002N_*.sql` đi kèm script triển khai chạy lại
an toàn `supabase/deploy/update-NN-*.sql` (dán vào SQL Editor), và được thêm vào `supabase/tests/run.sh`
(chạy 2 lần để kiểm tra idempotent). Chuỗi giao diện và mã lỗi ở `src/lib/i18n/vi.ts`.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: làm song song được (khác file, không phụ thuộc)
- **[Story]**: US1 nạp tracking · US2 hợp đồng · US3 dashboard · US4 thông báo

---

## Phase 1: Setup

- [x] T001 Tạo nhánh `002-hop-dong-luy-ke-cap-hang` từ `main` mới nhất; thêm `serverActions: { bodySizeLimit: "5mb" }` vào `next.config.ts` (research R7)
- [x] T002 [P] Tạo thư mục `src/lib/tracking/`, `tests/unit/tracking/fixtures/`, `src/components/tracking-import/`
- [x] T003 [P] Dựng fixture rút gọn từ dữ liệu thật (chỉ đọc `Long Phu/Du lieu luy ke`, không sửa file gốc) vào `tests/unit/tracking/fixtures/`: `tracking_bao_no_TV_v72.csv` (~20 dòng, 3 NCC), `tracking_bao_no_VD_v74.csv` (giữ 2 dòng trùng khoá và 1 dòng ngày trống), `tracking_bao_no_MT_v25.csv`, `tracking_lan_cap_hang_thau_phu_v26.csv`, `ncc_info_AnNam.json`, `ncc_info_VinaSteel.json`, `danh_muc_vat_tu_AnNam.json`, bản cũ `tracking_bao_no_TV_v70.csv`, file `x.bak_20261128`, và `Du lieu luy ke.zip` chứa tất cả
- [x] T004 [P] Thêm mã lỗi và chuỗi mới vào `src/lib/i18n/vi.ts`: `TRACKING_NO_FILES`, `TRACKING_BAD_COLUMNS`, `TRACKING_DUPLICATE_EVENT`, `TRACKING_STALE`, `TRACKING_UNMATCHED_SUPPLIER`, `CONTRACT_DUPLICATE_NO`, `CONTRACT_APPENDIX_PARENT`, `CONTRACT_SUPPLIER_MISMATCH` (contracts/server-actions.md)

---

## Phase 2: Foundational (chặn mọi user story)

- [x] T005 Viết test SQL `supabase/tests/permissions_002.test.sql`: 4 quyền mới có trong `app_permissions`; vai trò hệ thống được bổ sung đúng mà không ghi đè vai trò đã chỉnh; `app_settings.contract_expiring_days = 30`
- [x] T006 Migration `supabase/migrations/20261129000020_contracts.sql` — phần nền: thêm quyền `contracts.view`, `contracts.write`, `tracking.import`, `volume.view` (data-model.md §Quyền mới); bổ sung quyền cho `requester`/`approver`/`viewer` bằng `array(select distinct …)`, chỉ thêm; bảng `app_settings` (data-model.md `app_settings.key`, `app_settings.value`) với `contract_expiring_days = 30`
- [x] T007 [P] Mở rộng `src/lib/roles.ts` / chỗ ẩn hiện menu để nhận 4 quyền mới (dùng `can(me, …)` như `src/app/(app)/layout.tsx`)
- [x] T008 Đăng ký migration + test mới vào `supabase/tests/run.sh`; chạy `pnpm test:db` xanh

**Checkpoint**: quyền và cài đặt sẵn sàng, các story bắt đầu được.

---

## Phase 3: User Story 1 — Nạp chi tiết cấp hàng từ file tracking (P1) 🎯 MVP

**Goal**: tải lên file nén `Du lieu luy ke` → xem trước → xác nhận → có lần cấp, dòng báo nợ, lũy kế đầu kỳ mới.
**Independent Test**: quickstart kịch bản 1–4 và 8–9; nạp lại cùng file → 0 thay đổi (SC-003).

### Tests cho US1 (viết trước)

- [x] T009 [P] [US1] Unit `tests/unit/tracking/csv.test.ts`: BOM, ô có dấu phẩy/ngoặc kép/xuống dòng, `""`, dòng trống cuối file (research R2)
- [x] T010 [P] [US1] Unit `tests/unit/tracking/versions.test.ts`: nhận diện 5 loại theo regex (contracts/tracking-import.md §1), chọn `_vNN` lớn nhất (TV v72 thắng v70, không hậu tố = v1), bỏ `.bak_*`, `_luu_tru/`, `_to_delete/`, `rebuild_*/`, `tracking_luy_ke_*`; chỉ xét trong `Du lieu luy ke/` nếu có
- [x] T011 [P] [US1] Unit `tests/unit/tracking/build-payload.test.ts`: fixture → `TrackingPayload`; thiếu cột bắt buộc → `TRACKING_BAD_COLUMNS` nêu tên file + cột; ngày `dd/mm/yyyy`/ISO/trống; `occurrence` = 1, 2 cho 2 dòng trùng ở VĐ (research R3); cảnh báo ngày trống và N nhảy số
- [x] T012 [P] [US1] Test SQL `supabase/tests/tracking_import.test.sql`: stage → đếm new; apply → bảng thật đúng số dòng; apply lại payload y hệt → toàn bộ unchanged; bỏ 1 lần cấp → `removed`, xuất hiện lại → `active`; công ty không có trong payload giữ nguyên; trùng khoá lần cấp → `TRACKING_DUPLICATE_EVENT`; lỗi giữa chừng → bảng thật không đổi, `status = failed`; dựng lại `material_baselines` đúng `qty`/`amount`/`to_round`/`as_of`/`source` (research R4); người không có `tracking.import` → `NOT_ALLOWED`; RLS đọc theo `volume.view` + phạm vi công ty

### Implementation cho US1

- [x] T013 [P] [US1] `src/lib/tracking/types.ts` + `schema.ts`: kiểu `TrackingPayload`, `TrackingPreview` và schema zod theo contracts/tracking-import.md §2–3; khai báo cột từng loại file một chỗ (constitution IV)
- [x] T014 [P] [US1] `src/lib/tracking/csv.ts`: parser RFC 4180 (làm T009 xanh)
- [x] T015 [P] [US1] `src/lib/tracking/versions.ts`: phân loại file + chọn phiên bản (làm T010 xanh)
- [x] T016 [US1] `src/lib/tracking/build-payload.ts`: đọc zip bằng `jszip` hoặc danh sách `File`, chuẩn hoá số/ngày, gán `occurrence`, gom cảnh báo (làm T011 xanh; phụ thuộc T013–T015)
- [x] T017 [US1] Migration `supabase/migrations/20261129000021_tracking_import.sql` — bảng:
  `tracking_imports` (data-model.md `tracking_imports.status` ∈ staged/applied/discarded/failed, `tracking_imports.versions`, `tracking_imports.summary`, `tracking_imports.storage_path`);
  `tracking_debit_lines` (data-model.md `tracking_debit_lines.company_id`, `.round_no`, `.ma_ncc`, `.name_key` generated `vn_fold(item_name)`, `.occurrence`, `.state` ∈ active/removed, UNIQUE `(company_id, round_no, ma_ncc, name_key, occurrence)`);
  `tracking_supply_events` (data-model.md `tracking_supply_events.seq_cum`, `.needs_check`, `.state`, UNIQUE `(company_id, ma_ncc, seq_cum)`);
  `tracking_supplier_map` (data-model.md `tracking_supplier_map.ma_ncc` PK), `tracking_material_map` (data-model.md `tracking_material_map.(ma_ncc, name_key)` PK), `tracking_catalog_aliases` (data-model.md `tracking_catalog_aliases.(ma_ncc, alias_key)` PK);
  3 bảng staging; RLS đọc theo `has_perm('volume.view')` + `auth_company()`/`auth_sees_all()`
- [x] T018 [US1] Cùng migration: hàm `tracking_import_stage(p jsonb)` (validate, ghi staging, ghép NCC/vật tư theo research R6, lấy ĐVT theo R5, tính new/changed/unchanged/removed, cảnh báo `needs_check`, trả `TrackingPreview`); `tracking_map_suppliers`, `tracking_map_materials`, `tracking_import_discard`; dọn staging quá 24 giờ
- [x] T019 [US1] Cùng migration: hàm `tracking_import_apply(import_id, p jsonb)`: một transaction, upsert theo khoá, đánh dấu `removed` chỉ cho công ty có mặt (contracts/tracking-import.md §4), cập nhật `last_import_id`, dựng lại `material_baselines` (research R4), áp dụng lựa chọn `ncc_info` (chỉ điền trường trống của `suppliers`; tạo hợp đồng để ở T030 khi US2 có), ghi `summary`; lỗi → `failed` (làm T012 xanh)
- [x] T020 [US1] Bucket riêng tư `tracking-imports` + policy (chỉ người có `tracking.import` ghi/đọc) trong cùng migration
- [x] T021 [US1] `supabase/deploy/update-15-nap-tracking.sql` (bản chạy lại an toàn của T017–T020) + thêm vào `run.sh` (chạy 2 lần)
- [x] T022 [US1] `src/lib/actions/tracking.ts`: `previewTrackingImport`, `confirmSupplierMap`, `confirmMaterialMap`, `applyTrackingImport`, `discardTrackingImport`, `getTrackingImportFile` theo contracts/server-actions.md; validate zod; kiểm tra `tracking.import`
- [x] T023 [US1] `src/components/tracking-import/dropzone.tsx`: chọn `.zip` hoặc nhiều file, gọi `build-payload` ở trình duyệt, tải file gốc lên bucket `tracking-imports`, hiện tiến trình
- [x] T024 [US1] `src/components/tracking-import/preview.tsx`: phiên bản đã chọn, bảng đếm theo loại, cảnh báo, lỗi chặn; chỉnh được ở 360px không cuộn ngang
- [x] T025 [US1] `src/components/tracking-import/mapping-editor.tsx`: ghép mã NCC chưa khớp (gợi ý sẵn), ghép tên vật tư (tìm kiếm danh mục); khối `ncc_info` với ô chọn điền trường + hiện `ghi_chu`
- [x] T026 [US1] Trang `src/app/(app)/quan-tri/nap-tracking/page.tsx` + mục "Nạp tracking" trong tab Quản trị: tải lên → xem trước → xác nhận/huỷ → kết quả; danh sách các lần nạp (người, thời điểm, phiên bản, số dòng) và tải lại file gốc (FR-007)
- [x] T027 [US1] Trang chi tiết NCC `src/app/(app)/nha-cung-cap/[id]/page.tsx`: thêm mục "Lần cấp hàng" theo công ty (lần thứ N, đợt, ngày, vật tư, khối lượng, cờ cần kiểm tra) và lũy kế từng vật tư

**Checkpoint**: US1 chạy độc lập; cột lũy kế trên phiếu đề nghị dùng số liệu tracking (quickstart #8).

---

## Phase 4: User Story 2 — Quản lý hợp đồng NCC (P1)

**Goal**: tạo/sửa/huỷ hợp đồng, phụ lục, dòng vật tư, file scan; gắn đơn đặt hàng; khởi tạo từ `ncc_info`.
**Independent Test**: spec US2 kịch bản 1–4; quickstart #5 (phần tạo hợp đồng).

### Tests cho US2

- [x] T028 [P] [US2] Test SQL `supabase/tests/contracts.test.sql`: trùng số hợp đồng (so theo `vn_fold`) → `CONTRACT_DUPLICATE_NO`; phụ lục phải có hợp đồng gốc cùng NCC → `CONTRACT_APPENDIX_PARENT`; trạng thái tính đúng (not_started/active/expiring/expired/cancelled) theo `app_settings.contract_expiring_days`; khối lượng hiệu lực = gốc + phụ lục, NULL = không giới hạn; gắn ĐĐH khác NCC → `CONTRACT_SUPPLIER_MISMATCH`; huỷ mềm + `audit_log`; RLS theo `contracts.view` và phạm vi công ty; không có cột đơn giá
- [ ] T029 [P] [US2] E2E `tests/e2e/contracts.spec.ts`: tạo HĐ nguyên tắc 3 vật tư trên viewport 360px, đính kèm PDF xem trực tiếp, gắn một ĐĐH

### Implementation cho US2

- [x] T030 [US2] Migration mới `20261129000022_contract_tables.sql` (020 đã chạy trên Supabase thật nên không sửa): `supplier_contracts` (data-model.md `supplier_contracts.contract_no` UNIQUE theo `vn_fold`, `.kind` ∈ framework/sale/appendix, `.parent_id` bắt buộc khi appendix và cùng `supplier_id`, `.valid_to >= .valid_from`, `.source` ∈ manual/ncc_info, `.cancelled_at`); `supplier_contract_companies` (data-model.md `supplier_contract_companies.(contract_id, company_id)` PK); `supplier_contract_lines` (data-model.md `supplier_contract_lines.material_id` NOT NULL, `.qty` NULL hoặc > 0, UNIQUE `(contract_id, material_id)`, không có đơn giá); `supplier_contract_files` + bucket `contract-files` (giới hạn `ATTACHMENT_MAX_MB`); `purchase_orders.contract_id` + trigger cùng NCC (data-model.md `purchase_orders.contract_id`); view `supplier_contracts_v` tính trạng thái; trigger `audit_row`; RLS
- [x] T031 [US2] Cùng migration: hàm `save_contract(p jsonb)`, `cancel_contract(id, reason)`, hàm `contract_qty(supplier, company, material)` trả khối lượng hiệu lực (data-model.md §1) (làm T028 xanh)
- [x] T032 [US2] Nối `tracking_import_apply` (T019): tạo hợp đồng `framework` từ `ncc_info` khi người dùng chọn, `source = 'ncc_info'`, công ty áp dụng = công ty có tracking của NCC (research R9); bổ sung test vào `tracking_import.test.sql`
- [x] T033 [US2] `supabase/deploy/update-16-hop-dong.sql` + `run.sh`
- [x] T034 [P] [US2] `src/lib/actions/contracts.ts`: `saveContract`, `cancelContract`, `uploadContractFile`, `deleteContractFile`, `linkPurchaseOrder` (contracts/server-actions.md); file scan tải thẳng từ trình duyệt lên Storage như ngăn hồ sơ phiếu (`src/components/contract-files.tsx`)
- [x] T035 [P] [US2] `src/components/contract-form.tsx`: loại, hợp đồng gốc (khi là phụ lục), NCC, công ty áp dụng (chọn nhiều), ngày, dòng vật tư tìm theo danh mục + khối lượng tuỳ chọn
- [x] T036 [US2] Trang `src/app/(app)/hop-dong/` (`page.tsx` danh sách lọc theo trạng thái/NCC, `moi/`, `[id]/` chi tiết + phụ lục + file + ĐĐH liên quan, `[id]/sua/`); thêm tab "Hợp đồng" trong nhóm Vật tư (`src/components/request-tabs.tsx`) khi có `contracts.view`
- [x] T037 [US2] Form đơn đặt hàng `src/components/po-form.tsx`: ô chọn hợp đồng còn hiệu lực của NCC đã chọn (không bắt buộc); trang NCC hiện danh sách hợp đồng thay cho ô `contract_no` cũ

**Checkpoint**: US1 + US2 chạy độc lập.

---

## Phase 5: User Story 3 — Dashboard khối lượng (P2)

**Goal**: tổng hợp NCC × công ty × vật tư: lũy kế cấp, giá trị báo nợ, đã đặt, khối lượng hợp đồng, còn lại/vượt.
**Independent Test**: spec US3 kịch bản 1–3; quickstart #5–6.

### Tests cho US3

- [x] T038 [P] [US3] Test SQL `supabase/tests/volume_dashboard.test.sql`: số liệu khớp tay trên fixture; `flag` over/outside_contract/unlimited/ok; lọc kỳ trả `qty_in_period` + lũy kế cuối kỳ; người chỉ xem VĐ chỉ thấy VĐ; dòng `removed` không được tính
- [ ] T039 [P] [US3] E2E `tests/e2e/volume.spec.ts`: dashboard ở 360px (dạng thẻ) và 1280px (bảng); từ dashboard xem chi tiết một vật tư ≤ 3 chạm; xuất Excel

### Implementation cho US3

- [x] T040 [US3] Migration `supabase/migrations/20261129000023_volume_dashboard.sql` (022 đã dùng cho bảng hợp đồng): view `volume_summary_v` (security invoker) và hàm `volume_summary(p_from, p_to, p_supplier, p_company, p_material, p_contract)` theo data-model.md §3 (`qty_supplied_cum`, `amount_cum`, `qty_ordered`, `qty_contract`, `qty_remaining`, `flag`); index cần thiết (làm T038 xanh)
- [x] T041 [US3] `supabase/deploy/update-17-khoi-luong.sql` + `run.sh`
- [x] T042 [US3] Trang `src/app/(app)/khoi-luong/page.tsx`: bộ lọc (NCC, công ty, vật tư, hợp đồng, khoảng thời gian), thẻ tóm tắt (vượt hợp đồng, sắp hết hạn, lần cấp mới nạp), bảng/thẻ tô cảnh báo; mục menu "Khối lượng" khi có `volume.view`
- [x] T043 [US3] Trang chi tiết `src/app/(app)/khoi-luong/[supplier]/[material]/page.tsx`: các lần cấp và dòng báo nợ tạo nên con số, theo công ty
- [x] T044 [P] [US3] Route `src/app/api/khoi-luong/xlsx/route.ts`: xuất file mới bằng `exceljs` cùng bộ lọc, tiêu đề tiếng Việt, số và ngày kiểu Việt Nam, tên `Khoi_luong_<yyyymmdd>.xlsx`

**Checkpoint**: US3 dùng được với dữ liệu từ US1 (+ US2 nếu có hợp đồng).

---

## Phase 6: User Story 4 — Thông báo trong app (P2)

**Goal**: chuông + danh sách + cài đặt; sinh thông báo vượt/ngoài hợp đồng, sắp hết hạn, chờ duyệt, kết quả nạp.
**Independent Test**: spec US4 kịch bản 1–4; quickstart #5, #7.

### Tests cho US4

- [x] T045 [P] [US4] Test SQL `supabase/tests/notifications.test.sql`: người nhận đúng theo quyền + phạm vi công ty, loại trừ người đã tắt loại đó; `dedupe_key` chặn trùng (nạp lại không sinh thêm, `ensure_expiry_notifications()` gọi 2 lần chỉ 1 thông báo); `notify_step` có tiêu đề + đường dẫn; người dùng chỉ đọc/sửa thông báo của mình

### Implementation cho US4

- [x] T046 [US4] Migration `supabase/migrations/20261129000024_notifications_v2.sql`: thêm cột `notifications.title`, `.body`, `.link`, `.ref_table`, `.ref_id`, `.dedupe_key` + UNIQUE `(user_id, dedupe_key)` (data-model.md §4); bảng `notification_prefs` (data-model.md `notification_prefs.(user_id, kind)` PK, `.enabled`); hàm `notification_recipients(kind, company_id, supplier_id)`; `ensure_expiry_notifications()` giới hạn 1 lần/giờ/người; cập nhật `notify_step` thêm tiêu đề/đường dẫn; RLS
- [x] T047 [US4] Nối `tracking_import_apply` (T019): sinh `over_contract`, `outside_contract`, `tracking_import` qua `notification_recipients` (làm T045 xanh)
- [x] T048 [US4] `supabase/deploy/update-18-thong-bao.sql` + `run.sh`
- [x] T049 [P] [US4] `src/lib/actions/notifications.ts`: `markRead`, `setNotificationPref`
- [x] T050 [P] [US4] `src/components/notification-bell.tsx`: số chưa đọc, danh sách gần nhất, bấm đi tới `link`; gắn vào `src/app/(app)/layout.tsx` (thanh trên và menu dưới điện thoại), gọi `ensure_expiry_notifications()` khi tải layout
- [x] T051 [US4] Trang `src/app/(app)/thong-bao/page.tsx`: danh sách đầy đủ, đánh dấu đã đọc tất cả, khối cài đặt bật/tắt từng loại

**Checkpoint**: cả 4 story hoàn tất.

---

## Phase 7: Polish & cross-cutting

- [ ] T052 [P] E2E `tests/e2e/tracking-import.spec.ts`: quickstart #1–4 với `Du lieu luy ke.zip` trên 360px và 1280px
- [x] T053 [P] Cập nhật `README.md` (mục Nạp tracking, Hợp đồng, Khối lượng) và hướng dẫn chạy `supabase/deploy/update-15…18` theo thứ tự
- [x] T054 Chạy toàn bộ `pnpm typecheck && pnpm lint && pnpm test && pnpm test:db && pnpm test:e2e`
- [x] T055 Chạy thử quickstart với **bản sao** đầy đủ thư mục `Du lieu luy ke` hiện tại trên môi trường dev; đối chiếu tổng khối lượng/giá trị lũy kế từng công ty với file tracking (SC-002); ghi kết quả vào PR
- [x] T056 Mở PR mô tả các mục spec đã đáp ứng (FR-001…FR-021, SC-001…SC-006) theo quy trình constitution

---

## Dependencies & Execution Order

```text
Phase 1 Setup ──▶ Phase 2 Foundational ──┬──▶ US1 (P1, MVP) ──┬──▶ US3 (P2)
                                         │                    └──▶ US4 (P2) ◀── cần T019
                                         └──▶ US2 (P1) ───────┬──▶ US3 (cột khối lượng HĐ)
                                                              └──▶ T032 nối vào T019
Tất cả ──▶ Phase 7 Polish
```

- US1 và US2 làm song song được sau Phase 2. T032 (tạo HĐ từ `ncc_info`) cần T019 + T030.
- US3 cần dữ liệu US1; khối lượng hợp đồng chỉ có khi có US2 (không có thì cột hợp đồng = trống).
- US4: phần chuông/danh sách/cài đặt làm độc lập; T047 cần T019; thông báo vượt hợp đồng có nghĩa khi có US2.
- Trong mỗi story: test → migration → deploy script → action → giao diện.

## Parallel Examples

```text
# Phase 1
T002, T003, T004 cùng lúc

# US1 — sau khi viết test
T009, T010, T011, T012 (test) cùng lúc → T013, T014, T015 cùng lúc → T016 → T017 → T018 → T019

# US2 song song với US1
T028, T029 cùng lúc → T030 → T031 → T034, T035 cùng lúc → T036, T037

# US3 / US4
T038, T039, T045 cùng lúc; T044, T049, T050 cùng lúc
```

## Implementation Strategy

1. **MVP = Phase 1 + 2 + US1**: nạp tracking, xem lần cấp theo NCC, cột lũy kế phiếu đề nghị dùng số liệu mới.
   Triển khai `update-15` lên Supabase thật, chạy nạp với dữ liệu thật, đối chiếu (T055) trước khi làm tiếp.
2. **+ US2**: hợp đồng, khởi tạo từ `ncc_info`, gắn ĐĐH → `update-16`.
3. **+ US3**: dashboard → `update-17`.
4. **+ US4**: thông báo → `update-18`.
Mỗi bước là một PR riêng, dùng được ngay khi gộp.

## Ghi chú hoãn E2E (29/11/2026)

T029, T039, T052 chưa làm: repo chưa có Playwright và chưa có Supabase riêng cho kiểm thử (chạy E2E trên
DB thật sẽ ghi dữ liệu thử vào hệ thống đang dùng). Thay thế tạm thời: kiểm tra tay trên site thật ở
viewport 360px (Khối lượng, Hợp đồng — không tràn ngang, dashboard hiện dạng thẻ) và đối chiếu số liệu
SC-002 bằng truy vấn. Cần một project Supabase thử nghiệm + dữ liệu mẫu ẩn danh trước khi viết E2E.

