# Contract: Server actions & RPC (002)

Mọi action trả `ActionResult<T>` như `src/lib/actions/result.ts`; mã lỗi mới thêm vào `src/lib/i18n/vi.ts`
kèm thông điệp tiếng Việt.

## Tracking (`src/lib/actions/tracking.ts`) — quyền `tracking.import`

| Action | Input | Output | RPC |
|--------|-------|--------|-----|
| `previewTrackingImport` | `TrackingPayload` | `TrackingPreview` | `tracking_import_stage(p jsonb) returns jsonb` |
| `confirmSupplierMap` | `{ maNcc, supplierId }[]` | `TrackingPreview` (tính lại) | `tracking_map_suppliers(import_id, p jsonb)` |
| `confirmMaterialMap` | `{ maNcc, itemName, materialId }[]` | `TrackingPreview` | `tracking_map_materials(import_id, p jsonb)` |
| `applyTrackingImport` | `{ importId, nccInfo: { maNcc, fill: string[], createContract: boolean }[] }` | `{ summary }` | `tracking_import_apply(import_id, p jsonb)` |
| `discardTrackingImport` | `{ importId }` | `void` | `tracking_import_discard(import_id)` |
| `getTrackingImportFile` | `{ importId }` | signed URL 5 phút | Storage |

Mã lỗi: `TRACKING_NO_FILES`, `TRACKING_BAD_COLUMNS`, `TRACKING_DUPLICATE_EVENT`, `TRACKING_STALE`
(staging đã bị huỷ/quá hạn), `TRACKING_UNMATCHED_SUPPLIER` (còn mã NCC chưa ghép khi xác nhận), `NOT_ALLOWED`.

## Hợp đồng (`src/lib/actions/contracts.ts`)

| Action | Quyền | RPC / bảng |
|--------|-------|------------|
| `saveContract(input)` (tạo/sửa kèm dòng vật tư, công ty áp dụng) | `contracts.write` | `save_contract(p jsonb) returns uuid` |
| `cancelContract({ id, reason })` | `contracts.write` | `cancel_contract(id, reason)` |
| `uploadContractFile` / `deleteContractFile` | `contracts.write` | Storage `contract-files` + bảng file |
| `linkPurchaseOrder({ poId, contractId \| null })` | `po.write` | update `purchase_orders.contract_id` (trigger kiểm tra) |

Mã lỗi: `CONTRACT_DUPLICATE_NO`, `CONTRACT_APPENDIX_PARENT`, `CONTRACT_SUPPLIER_MISMATCH`, `VALIDATION`.

## Dashboard (`src/app/(app)/khoi-luong`) — quyền `volume.view`

- Đọc: `rpc('volume_summary', { p_from, p_to, p_supplier, p_company, p_material, p_contract })`.
- Chi tiết: bảng `tracking_supply_events` + `tracking_debit_lines` theo `(company, ma_ncc, material)`.
- Xuất Excel: route `GET /api/khoi-luong/xlsx?<cùng bộ lọc>` → file mới (exceljs), tên
  `Khoi_luong_<yyyymmdd>.xlsx`; số liệu cùng hàm `volume_summary`.

## Thông báo (`src/lib/actions/notifications.ts`) — mọi người đăng nhập

| Action | RPC |
|--------|-----|
| `markRead({ ids \| 'all' })` | update `notifications` của chính mình |
| `setNotificationPref({ kind, enabled })` | upsert `notification_prefs` |
| (layout) đếm chưa đọc + `ensure_expiry_notifications()` | RPC idempotent, giới hạn 1 lần/giờ/người |
