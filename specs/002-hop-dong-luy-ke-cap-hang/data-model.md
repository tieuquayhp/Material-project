# Data Model: 002

Quy ước chung giống spec 001: khoá `uuid` (trừ bảng log dùng `bigint identity`), `created_at/created_by`,
huỷ mềm bằng `cancelled_at/cancelled_by`, RLS bật trên mọi bảng, ghi qua hàm `security definer` khi cần
kiểm tra nghiệp vụ. Bảng có sẵn được dùng lại: `suppliers`, `materials`, `companies`, `purchase_orders`,
`material_baselines`, `notifications`, `profiles`, `app_permissions`, `app_roles`, `audit_log`.

## Quyền mới (`app_permissions`)

| code | feature | label |
|------|---------|-------|
| `contracts.view` | Hợp đồng NCC | Xem hợp đồng, file scan |
| `contracts.write` | Hợp đồng NCC | Tạo, sửa, huỷ hợp đồng; gắn đơn đặt hàng |
| `tracking.import` | Dữ liệu tracking | Nạp tracking, ghép mã NCC/vật tư |
| `volume.view` | Khối lượng | Xem dashboard khối lượng và giá trị báo nợ |

Vai trò hệ thống được bổ sung (chỉ thêm, không ghi đè vai trò đã chỉnh): `requester` += `contracts.view`,
`volume.view`; `approver`, `viewer` += `contracts.view`, `volume.view`. `admin` luôn có mọi quyền.
Phạm vi công ty dùng lại `auth_company()` / `auth_sees_all()`.

## 1. Hợp đồng

### `supplier_contracts`
| Cột | Kiểu | Ràng buộc / ghi chú |
|-----|------|---------------------|
| id | uuid PK | |
| contract_no | text | NOT NULL, UNIQUE (so sánh theo `vn_fold`), FR-008 |
| kind | text | `framework` (HĐ nguyên tắc) / `sale` (HĐ mua bán) / `appendix` (phụ lục) |
| parent_id | uuid → supplier_contracts | bắt buộc khi `kind = appendix`, cùng `supplier_id` với hợp đồng gốc |
| supplier_id | uuid → suppliers | NOT NULL |
| signed_date | date | |
| valid_from, valid_to | date | `valid_to >= valid_from`; trống = không thời hạn |
| note | text | |
| source | text | `manual` / `ncc_info` |
| source_ref | text | ví dụ `ncc_info_AnNam.json` |
| cancelled_at, cancelled_by | | huỷ mềm (FR-012) |
| created_at/by, updated_at/by | | trigger `audit_row` |

**Trạng thái (tính, không lưu)** — view `supplier_contracts_v`:
`cancelled` nếu `cancelled_at` có giá trị → `not_started` nếu `current_date < valid_from` →
`expired` nếu `current_date > valid_to` → `expiring` nếu `valid_to - current_date <= app_settings.contract_expiring_days` → `active`.

### `supplier_contract_companies`
`(contract_id, company_id)` PK — công ty áp dụng (FR-008).

### `supplier_contract_lines`
| Cột | Kiểu | Ghi chú |
|-----|------|---------|
| id | uuid PK | |
| contract_id | uuid → supplier_contracts ON DELETE CASCADE | |
| line_no | int | |
| material_id | uuid → materials | NOT NULL |
| unit | text | mặc định ĐVT của vật tư |
| qty | numeric | NULL = không giới hạn (FR-009, edge case); `> 0` nếu có |
| note | text | |
UNIQUE `(contract_id, material_id)`. **Không có cột đơn giá.**

Khối lượng hợp đồng hiệu lực của `(supplier, company, material)` = tổng `qty` của hợp đồng gốc và phụ lục
không huỷ, có áp dụng cho `company`, trạng thái `active`/`expiring`; nếu có dòng `qty IS NULL` → không giới hạn.

### `supplier_contract_files`
Giống `request_attachments`: `id, contract_id, storage_path ({contract_id}/{uuid}-{tên}), file_name,
mime, size, uploaded_at/by, deleted_at/by`. Bucket riêng tư `contract-files`, giới hạn `ATTACHMENT_MAX_MB`.

### Thay đổi bảng có sẵn
- `purchase_orders.contract_id uuid → supplier_contracts` NULL (FR-011). Trigger kiểm tra: cùng
  `supplier_id`, hợp đồng không huỷ.
- `suppliers.contract_no` giữ nguyên để tương thích; màn hình NCC hiển thị danh sách hợp đồng mới.

## 2. Tracking

### `tracking_imports`
| Cột | Kiểu | Ghi chú |
|-----|------|---------|
| id | bigint identity PK | |
| status | text | `staged` → `applied` / `discarded` / `failed` |
| file_name | text | tên file nén hoặc "N file" |
| storage_path | text | trong bucket `tracking-imports` (FR-007) |
| versions | jsonb | `{ "bao_no_TV": "tracking_bao_no_TV_v72.csv", ... , "ncc_info": {...} }` (FR-001a) |
| summary | jsonb | số dòng theo loại: new / changed / unchanged / removed / unmatched; cảnh báo |
| created_at/by, applied_at/by | | |
Chỉ một lần nạp `staged` cho mỗi người tại một thời điểm; staging quá 24 giờ bị dọn.

### Staging: `tracking_stage_debit_lines`, `tracking_stage_supply_events`, `tracking_stage_ncc_info`
Cùng cột với bảng thật bên dưới + `import_id`. Xoá sau khi áp dụng/huỷ.

### `tracking_debit_lines` — dòng báo nợ (từ `tracking_bao_no_*`)
| Cột | Kiểu | Ghi chú |
|-----|------|---------|
| id | uuid PK | |
| company_id | uuid → companies | TV/VD/MT theo tên file |
| round_no | int | `so_dot` |
| ma_ncc | text | mã trong tracking |
| supplier_id | uuid → suppliers | qua `tracking_supplier_map`; NULL = chưa khớp |
| item_name | text | `ten_vat_tu` gốc |
| name_key | text | `vn_fold(item_name)` (generated) |
| occurrence | int | thứ tự trong cùng khoá (R3) |
| material_id | uuid → materials | NULL = chưa khớp |
| unit | text | theo R5 |
| doc_date | date | `ngay_lap_ho_so`, có thể NULL |
| qty_period, qty_cum | numeric | |
| amount_period, amount_cum | numeric | giá trị trước thuế, chỉ đọc (FR-001c) |
| state | text | `active` / `removed` |
| first_import_id, last_import_id | bigint → tracking_imports | |
UNIQUE `(company_id, round_no, ma_ncc, name_key, occurrence)`.

### `tracking_supply_events` — lần cấp (từ `tracking_lan_cap_hang_thau_phu`)
| Cột | Kiểu | Ghi chú |
|-----|------|---------|
| id | uuid PK | |
| company_id | uuid → companies | cột `thau_phu` (TV/VD/MT) |
| ma_ncc, supplier_id | | như trên |
| seq_cum | int | `lan_cap_hang_luy_ke` = N |
| round_no | int | `so_dot` |
| seq_in_round | int | `so_lan_cap_trong_dot` |
| request_no, request_date | text, date | `so_pdn`, `ngay_pdn` |
| note | text | `ghi_chu` (giữ nguyên, kể cả "cần đối chiếu bìa HSBN") |
| needs_check | boolean | true nếu ghi chú chứa "doi chieu"/"đối chiếu" hoặc N nhảy/trùng |
| state, first_import_id, last_import_id | | như trên |
UNIQUE `(company_id, ma_ncc, seq_cum)`.

Dòng vật tư của một lần cấp = các `tracking_debit_lines` cùng `(company_id, ma_ncc, round_no)`.

### `tracking_supplier_map`
`ma_ncc text PK, supplier_id uuid → suppliers NOT NULL, confirmed_by, confirmed_at`.

### `tracking_material_map`
`(ma_ncc, name_key) PK, material_id → materials NOT NULL, confirmed_by, confirmed_at`.

### `tracking_catalog_aliases` (từ `danh_muc_vat_tu_*`)
`(ma_ncc, alias_key) PK, standard_name, unit, source_file` — chỉ để ghép và lấy ĐVT, thay toàn bộ mỗi lần nạp.

### Thay đổi `material_baselines`
Không đổi cấu trúc; nội dung của công ty có trong lần nạp được dựng lại theo R4.

## 3. Dashboard

### View `volume_summary_v` (security invoker; lọc theo RLS của bảng nguồn)
Mỗi dòng `(company_id, supplier_id | ma_ncc, material_id | name_key)`:
`qty_supplied_cum` (dòng báo nợ `active`, đợt lớn nhất), `amount_cum`, `last_round`, `last_doc_date`,
`qty_ordered` (tổng `purchase_order_lines.qty_ordered` của đơn không huỷ, cùng NCC/công ty/vật tư),
`qty_contract` (theo quy tắc ở mục 1, NULL = không giới hạn), `qty_remaining = qty_contract - qty_supplied_cum`,
`flag` (`over` / `outside_contract` / `ok` / `unlimited`).
Hàm `volume_summary(p_from date, p_to date, p_supplier uuid, p_company uuid, p_material uuid, p_contract uuid)`
trả thêm `qty_in_period` (tổng `qty_period` của các đợt có `doc_date` trong kỳ) và lũy kế đến cuối kỳ (FR-015).

RLS: `tracking_debit_lines` / `tracking_supply_events` đọc được khi `has_perm('volume.view')` và
(`company_id = auth_company()` hoặc `auth_sees_all()`); `supplier_contracts` đọc khi `has_perm('contracts.view')`
và hợp đồng có ít nhất một công ty trong phạm vi.

## 4. Thông báo

### `notifications` (bảng có sẵn) — thêm cột
`title text NOT NULL DEFAULT ''`, `body text NOT NULL DEFAULT ''`, `link text`, `ref_table text`,
`ref_id text`, `dedupe_key text`. UNIQUE `(user_id, dedupe_key)` khi `dedupe_key` có giá trị.
`kind`: `approval_pending` (có sẵn), `over_contract`, `outside_contract`, `contract_expiring`, `tracking_import`.

### `notification_prefs`
`(user_id, kind) PK, enabled boolean NOT NULL DEFAULT true` (FR-020).

### `app_settings`
`key text PK, value jsonb, updated_at/by`. Khởi tạo: `contract_expiring_days = 30`.

### Người nhận (`notification_recipients(kind, company_id, supplier_id)`)
- `over_contract`, `outside_contract`: có `volume.view` và phạm vi gồm `company_id`.
- `contract_expiring`: có `contracts.view` và phạm vi gồm ít nhất một công ty của hợp đồng.
- `tracking_import`: người nạp + người có `tracking.import`.
- `approval_pending`: như `notify_step` hiện có.
Loại trừ người có `notification_prefs.enabled = false` cho loại đó. `dedupe_key` ví dụ:
`over:<company>:<ma_ncc>:<name_key>:<round>`, `expiring:<contract_id>:<valid_to>`.

## Chuyển trạng thái

```text
tracking_imports:  staged ──xác nhận──▶ applied
                     │  └──huỷ / quá 24h──▶ discarded
                     └──lỗi khi áp dụng──▶ failed (không ghi gì vào bảng thật)
tracking_* rows:   (mới) active ──không còn trong file mới──▶ removed ──xuất hiện lại──▶ active
supplier_contracts: not_started → active → expiring → expired   (tính theo ngày); bất kỳ → cancelled
```
