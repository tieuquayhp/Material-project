# Data Model: Quản lý phiếu đề nghị vật tư

**Feature**: [spec.md](./spec.md) | **Research**: [research.md](./research.md)

Postgres (Supabase). Mọi bảng có `id uuid pk`, `created_at`, `created_by`, `updated_at`, `updated_by`
trừ khi ghi khác. Không xoá cứng bảng nghiệp vụ: dùng `cancelled_at` / `is_active`.

## Danh mục

### units (đơn vị người dùng)
| Cột | Kiểu | Ghi chú |
|-----|------|---------|
| name | text | "Tư vấn", "Viễn Đông", "Miền Trung", "BĐH Long Phú 1", "Phòng Xây lắp TCT"… |
| company_id | uuid → companies, null | đơn vị thuộc một công ty đề nghị; null với BDCC/phòng TCT |
| sees_all_companies | bool | true cho BĐH, phòng TCT, quản trị |

### companies (công ty đề nghị)
| Cột | Kiểu | Ghi chú |
|-----|------|---------|
| code | text unique | `TV`, `VD`, `MT` |
| name | text | Tư vấn / Viễn Đông / Miền Trung |
| number_suffix | text | `TV`, `BĐVĐ`, `BĐMT` (dùng trong số phiếu) |
| number_aliases | text[] | `{"BĐTV","TV"}` để chuẩn hoá dữ liệu cũ |
| number_format | text | mặc định `{n}/{suffix}` |
| reset_yearly | bool | mặc định false |

### work_items (hạng mục / gói thầu)
`name` unique, `aliases text[]`, `is_active`. Ví dụ: Early Work, Gói thầu T8, Power House,
Mương cáp – nhà PHB, Bê tông đúc sẵn, Pipe Racks, Chưa phân loại.

### materials (danh mục vật tư, dùng lại từ artifact)
`code`, `name`, `unit`, `group` (VLXD, VLPT, CCDC, VLCĐ, VLTN, VLCX…), `is_steel bool`,
`steel_length_m numeric null` (11.7, 6…), `steel_unit_weight numeric null` (kg/m, vd D10 = 0.617).

### suppliers (nhà cung cấp)
`code`, `name`, `tax_code`, `is_active`.

## Người dùng & phân quyền

### profiles (1–1 với `auth.users`)
`full_name`, `position` (chức vụ), `unit_id → units`, `roles text[]` ⊂ {`viewer`,`requester`,`approver`,
`admin`}, `is_active`.

Hàm trợ giúp RLS: `auth_unit()`, `auth_company()`, `auth_sees_all()`, `has_role(text)`.

## Phiếu đề nghị

### requests
| Cột | Kiểu | Ràng buộc / ghi chú |
|-----|------|---------------------|
| form_type | enum `steel`,`other` | chọn mẫu xuất |
| company_id | uuid → companies | RLS theo cột này |
| request_no | text | hiển thị, vd `128/TV` |
| request_no_seq | int | số thứ tự |
| legacy_no | text null | số gốc từ Lark, vd `127/ TV` |
| legacy_id | text unique null | mã bản ghi Lark `rec…` |
| request_date | date | ngày đề nghị |
| round_label | text | "Lần 3 - Tháng 10/2026" |
| work_item_id | uuid → work_items | hạng mục (Khác) / gói thầu (Thép) |
| requester_name, requester_position | text | in trên phiếu |
| addressees | text[] | Kính gửi |
| delivery_place, receiver_name | text | |
| debit_company_text | text | "Số vật tư nói trên sẽ được báo nợ/phân bổ cho Công ty …" |
| expected_date, delivered_date | date null | |
| note | text | |
| status | enum | xem state machine |
| workflow_version_id | uuid null → approval_workflows | chụp khi gửi duyệt |
| current_step_order | int null | |
| return_reason | text null | |
| cancelled_at, cancelled_by | | huỷ mềm |

Ràng buộc: `UNIQUE(company_id, request_no_seq)`; `request_date` bắt buộc; `expected_date < request_date`
chỉ cảnh báo.

### request_lines
| Cột | Kiểu | Ghi chú |
|-----|------|---------|
| request_id | uuid → requests | |
| line_no | int | thứ tự STT |
| material_id | uuid null → materials | null = tên tự do |
| name, unit | text | chụp từ danh mục hoặc gõ tay |
| qty_requested | numeric | Khác: số lượng; Thép: số cây |
| qty_approved | numeric null | cột "Duyệt"; ≤ qty_requested |
| spec_text | text | nhãn hiệu, quy cách, thông số |
| purpose | text | mục đích sử dụng |
| needed_date | date null | ngày đề nghị cấp |
| **Chỉ Thép** | | |
| design_qty_t | numeric null | SL thiết kế (tấn) |
| bar_length_m | numeric null | 11.7 / 6 |
| unit_weight | numeric null | kg/m |
| kg_requested | numeric generated | `round(qty_requested * unit_weight * bar_length_m)` |
| kg_approved | numeric generated | tương tự với qty_approved |
| stock_pcs, stock_kg | numeric null | tồn kho |
| prev_pcs, prev_kg | numeric null | luỹ kế hết kỳ trước, chụp khi gửi duyệt |
| free_text | bool | dòng nhập từ dữ liệu cũ |

Suy ra (view `request_line_progress`): `qty_ordered`, `qty_received` từ đơn đặt hàng / nhập kho.

### attachments
`request_id`, `slot` enum {`pdn`,`delivery_note`,`supplier_payment_request`,`payment_file`,`debit_file`}
(Phiếu đề nghị, Phiếu giao hàng, Đề nghị TT NCC, Hồ sơ TT, Hồ sơ báo nợ), `file_name`, `mime`, `size`,
`storage_path null`, `lark_token null`, `source` enum {`app`,`lark`}, `removed_at null`.
Storage bucket `attachments/{company_code}/{request_id}/…`, policy giống `requests`.

## Duyệt

### approval_workflows
`company_id null` (null = mọi công ty), `form_type null`, `name`, `version int`, `is_active`,
`superseded_by null`. Chọn quy trình: khớp cụ thể nhất (company + form_type) → (company) → (form_type) → mặc định.

### approval_steps
`workflow_id`, `step_order`, `name` (vd "Chỉ huy trưởng"), `assignee_user_id null`,
`assignee_role_key null` (vd `chi_huy_truong@company`), `can_edit_approved_qty bool`,
`comment_only bool`, `signature_cell_key text` (khóa trong map Excel để in tên).

Quy trình mặc định (seed): 1 Chỉ huy trưởng đơn vị (sửa số Duyệt) → 2 BĐH / Bộ phận vật tư (sửa số
Duyệt) → 3 Phòng Xây lắp TCT (ý kiến) → 4 Phòng Kinh doanh TCT → 5 Phó TGĐ phụ trách.

### approval_actions
`request_id`, `step_order`, `step_name`, `actor_id`, `action` enum {`submit`,`approve`,`return`,`comment`,
`reassign`}, `comment`, `qty_changes jsonb`, `at timestamptz`.

### step_delegations
`step_id`, `from_user`, `to_user`, `valid_from`, `valid_to` (người thay thế khi vắng).

## Đơn đặt hàng

### purchase_orders
`request_id`, `supplier_id`, `po_no`, `order_date`, `expected_date`, `note`, `status` enum
{`open`,`partially_received`,`received`,`cancelled`}.

### purchase_order_lines
`po_id`, `request_line_id`, `qty_ordered`, `qty_received` (cập nhật từ nhập kho, hoặc nhập tay ở v1).
Kiểm tra: `sum(qty_ordered) ≤ qty_approved` theo dòng, vượt thì cần cờ `over_confirmed`.

## Nhật ký & khác

### audit_log
`table_name`, `row_id`, `action` {insert, update, status_change, cancel}, `actor_id`, `at`,
`old jsonb`, `new jsonb`. Ghi bằng trigger trên `requests`, `request_lines`, `attachments`,
`purchase_orders`, `approval_*`. Không ai được UPDATE/DELETE (RLS chặn).

### request_counters
`company_id`, `year`, `last_no`. PK (`company_id`, `year`).

### notifications
`user_id`, `request_id`, `kind`, `read_at`.

### excel_templates
`form_type`, `version`, `storage_path`, `map jsonb` (bản đồ ô), `is_active`, `uploaded_by`.

## State machine: requests.status

```text
draft ──submit──▶ in_review(step k) ──approve(k<n)──▶ in_review(step k+1)
  ▲                    │  └─approve(k=n)──▶ approved ──first PO──▶ ordered ──all received──▶ delivered
  └──────return────────┘
draft | in_review | approved ──cancel (khi chưa có PO hiệu lực)──▶ cancelled
```

- Chỉ `draft` mới sửa được nội dung (trừ `qty_approved` ở bước có quyền).
- `ordered` / `delivered` do trigger từ `purchase_order_lines` cập nhật (FR-008).
- Dữ liệu cũ nhập vào: `approved` hoặc `delivered`, `workflow_version_id = null`.
