# Contract: Server Actions & Route Handlers

Giao diện duy nhất app cung cấp là web UI; các hành động sau là hợp đồng giữa UI và server
(Next.js Server Actions trừ khi ghi là Route Handler). Mọi hành động chạy với phiên Supabase của người
dùng nên RLS luôn áp dụng. Lỗi trả về dạng `{ ok: false, code, message }` với `message` tiếng Việt.

## Phiếu

| Action | Input | Output | Quyền / lỗi |
|--------|-------|--------|-------------|
| `createRequest` | `{ formType, companyId, requestDate, workItemId, header…, lines[] }` | `{ id, requestNo }` | `requester` của công ty; `DUPLICATE_NO`, `VALIDATION` |
| `updateRequest` | `{ id, patch, lines[] }` | `{ id }` | chỉ khi `draft`; `NOT_EDITABLE` |
| `suggestRequestNo` | `{ companyId }` | `{ requestNo, seq }` | xem trước, không giữ số |
| `cancelRequest` | `{ id, reason }` | `{ id }` | `HAS_ACTIVE_PO` nếu còn đơn |
| `listRequests` | `{ q, companyId?, status?, workItemId?, month?, hasPdnFile?, page, pageSize }` | `{ rows[], total, counts }` | RLS |
| `getRequest` | `{ id }` | phiếu + dòng + file + lượt duyệt + nhật ký | RLS |

## Duyệt

| Action | Input | Output | Ghi chú |
|--------|-------|--------|---------|
| `submitRequest` | `{ id }` | `{ status, currentStep }` | `NO_WORKFLOW` nếu không có quy trình |
| `approveStep` | `{ id, comment?, approvedQty?: {lineId: qty}[] }` | `{ status, currentStep }` | gọi RPC `approve_request`; `NOT_ASSIGNEE`, `QTY_EXCEEDS_REQUESTED` |
| `returnRequest` | `{ id, reason }` | `{ status: 'draft' }` | reason bắt buộc |
| `commentStep` | `{ id, comment }` | `{}` | bước `comment_only` |
| `listMyPending` | `{}` | phiếu đang ở bước của tôi | dùng cho badge |

## Quản trị

`upsertWorkflow({ companyId?, formType?, steps[] })` → tạo **phiên bản mới**, không sửa bản đang dùng.
`upsertUser`, `setUserActive`, `upsertCompany`, `upsertWorkItem`, `upsertMaterial`, `upsertSupplier`,
`uploadExcelTemplate({ formType, file, map })` (kiểm tra mọi ô trong `map` tồn tại trong sheet).

## Đính kèm

`uploadAttachment({ requestId, slot, file })` → `{ id }` (`FILE_TOO_LARGE` theo cấu hình, mặc định 20 MB);
`removeAttachment({ id })` (huỷ mềm); `getAttachmentUrl({ id })` → signed URL 10 phút.

## Đơn đặt hàng

`createPurchaseOrder({ requestId, supplierId, lines: [{ requestLineId, qty }], overConfirmed? })`
→ `{ id, poNo }` (`REQUEST_NOT_APPROVED`, `OVER_APPROVED_QTY` nếu vượt mà chưa xác nhận);
`receivePurchaseOrder({ poId, lines: [{ poLineId, qtyReceived }] })`.

## Route Handlers (tải file)

| Method & path | Kết quả |
|---------------|---------|
| `GET /api/requests/{id}/export.xlsx` | Phiếu theo mẫu Thép/Khác; tên file `PDN_{số}_{yyyymmdd}.xlsx` |
| `GET /api/requests/export.xlsx?{filters}` | Danh sách theo bộ lọc |
| `GET /api/import/report/{runId}` | Báo cáo đối soát nhập dữ liệu cũ (CSV) |
