# Research: Quản lý phiếu đề nghị vật tư

**Feature**: [spec.md](./spec.md) | **Plan**: [plan.md](./plan.md) | **Date**: 2026-11-28

Nền tảng do người dùng chọn: Next.js + Supabase + Vercel (2026-11-28). Mục này ghi các quyết định kỹ
thuật còn lại.

## R1. Xuất Excel giữ nguyên mẫu

**Phát hiện khi đọc 2 file mẫu** (`templates/excel/de-xuat-vat-tu-thep.xlsx`, `de-xuat-vat-tu-khac.xlsx`):

- Cả hai có `xl/drawings/drawing1.xml`: các đường gạch chân dạng shape (Straight Connector) dưới tiêu đề
  "CÔNG TY …" và "Độc lập - Tự do - Hạnh phúc".
- Mẫu Thép có `comments1.xml` + `vmlDrawing1.vml` (ghi chú ô G20…), `calcChain.xml`, vùng in
  `$A$1:$Y$48`, lặp tiêu đề `$17:$19`, khổ ngang, 64 ô gộp, công thức dạng `=+ROUND(N22*$E22*$D22,0)`.
- Mẫu Khác: vùng in `$A$1:$J$43`, khổ dọc, 51 ô gộp, mỗi dòng vật tư gộp `G:H`.
- Mẫu Thép có rất nhiều defined name rác ẩn (`__`, `____…tu4`) và 3 ô `#REF!` (G20, G21, G27).
- Cả hai mẫu đang chứa dữ liệu mẫu thật (dòng vật tư, tên người ký).

**Decision**: Điền mẫu bằng cách sửa trực tiếp XML trong gói `.xlsx` (OOXML patching) ở phía server
Node: mở zip bằng `jszip`, sửa `xl/worksheets/sheet1.xml` (và `sharedStrings`/inline string) bằng
`@xmldom/xmldom`, giữ nguyên mọi phần khác byte-for-byte; xoá `calcChain.xml` và đặt
`<calcPr fullCalcOnLoad="1"/>` để Excel tính lại công thức khi mở.

Chèn dòng khi phiếu dài hơn mẫu: một hàm `insertRows(sheet, atRow, n)` dịch `<row r>` / `<c r>`,
`mergeCell`, tham chiếu trong công thức (dòng ≥ atRow), anchor của drawing/VML nằm dưới, `printArea`,
`conditionalFormatting`, `dataValidation`; dòng mới sao chép style và công thức của "dòng mẫu" khai báo
trong cấu hình.

**Rationale**: openpyxl và ExcelJS đều **làm mất shape trong drawing** (đường gạch chân) và một phần
comment VML, vi phạm nguyên tắc III của constitution. Sửa XML tại chỗ là cách duy nhất bảo đảm phần
không đụng tới giữ nguyên tuyệt đối, và chạy được trong Vercel Function Node.

**Alternatives considered**:
- openpyxl trên Vercel Python Function: giữ style/công thức tốt, nhưng mất shape; `insert_rows` không
  dịch ô gộp và công thức. Loại.
- ExcelJS: mất shape, xử lý ô gộp khi chèn dòng chưa ổn. Loại.
- `xlsx-template` / `xlsx-populate`: ý tưởng giống (sửa XML), nhưng ít được bảo trì và không xử lý anchor
  drawing khi chèn dòng. Dùng làm tham khảo, tự viết phần lõi nhỏ có test.
- Mẫu có sẵn 40 dòng và ẩn dòng thừa: đơn giản nhưng giới hạn số dòng; giữ làm phương án dự phòng.

**Việc chuẩn bị mẫu** (một lần, có review của người dùng): tạo bản "mẫu sạch" từ 2 file gốc: xoá dữ
liệu mẫu, sửa `#REF!`, bỏ defined name rác, giữ nguyên định dạng. Lưu dưới `templates/excel/` kèm file
cấu hình ô `*.map.json`. File gốc giữ nguyên để đối chiếu.

## R2. Phân quyền theo đơn vị

**Decision**: Postgres Row Level Security của Supabase. Mỗi `profiles` có `unit_id`; các bảng nghiệp vụ
có `company_id`. Policy: người dùng thấy dòng khi `company_id = auth_unit()` hoặc đơn vị của họ có cờ
`sees_all_companies` (BDCC/BĐH, phòng TCT), hoặc họ là người duyệt bước hiện tại của phiếu.

**Rationale**: Chặn ở tầng dữ liệu nên lỗi giao diện không làm lộ phiếu công ty khác (SC-009). Test
được bằng SQL với các JWT giả lập.

**Alternatives**: kiểm tra quyền ở API route. Dễ sót; loại làm cơ chế chính, chỉ dùng thêm cho thông báo lỗi.

## R3. Quy trình duyệt cấu hình được

**Decision**: Bảng `approval_workflows` (theo `company_id` + `form_type`, có `version`) và
`approval_steps` (thứ tự, tên, `assignee_role` hoặc `assignee_user_id`, `can_edit_approved_qty`,
`comment_only`). Khi gửi duyệt, phiếu chụp `workflow_version_id` để thay đổi quy trình không ảnh hưởng
phiếu đang chạy. Chuyển bước thực hiện bằng hàm Postgres `approve_request()` /
`return_request()` (SECURITY DEFINER, một transaction) để kiểm tra quyền, ghi `approval_actions` và
`audit_log` cùng lúc.

**Rationale**: Đúng ý "cài đặt tùy biến như intranet"; logic chuyển trạng thái nằm một chỗ, test được.

**Alternatives**: thư viện workflow engine (Temporal, n8n): quá nặng cho < 50 người dùng.

## R4. Đánh số phiếu không trùng

**Decision**: Bảng `request_counters(company_id, year, last_no)`; hàm `next_request_no(company)` dùng
`UPDATE … RETURNING` trong transaction. Ràng buộc `UNIQUE(company_id, request_no_normalized)`. Định dạng
lấy từ `companies.number_format` (mặc định `{n}/{code}`, ví dụ `128/TV`, `112/BĐVĐ`).

**Rationale**: Hai người lưu cùng lúc vẫn nhận số khác nhau (edge case trong spec).

**Mở**: số phiếu có đánh lại từ 1 mỗi năm không? Mặc định **không** (dữ liệu hiện tại đánh liên tục);
cấu hình được qua `reset_yearly`.

## R5. Luỹ kế thép

**Decision**: View `steel_cumulative` tính theo (`company_id`, `package`, `material_id`) tổng số cây/kg
đã duyệt của các phiếu Thép đã duyệt có ngày trước phiếu hiện tại. Khi gửi duyệt, giá trị "KL cấp đến
hết kỳ trước" được chụp vào dòng (`prev_qty_pcs`, `prev_qty_kg`) để phiếu đã in không thay đổi về sau.

## R6. Nhập dữ liệu cũ

**Decision**: Script Node `scripts/import-legacy.ts` đọc (a) mảng `PSNAP` + `LARKF` trích từ artifact
hiện có, (b) export collection `pdn` của artifact (ghi đè/sửa/xoá/thêm mới). Upsert theo `legacy_id`
(mã bản ghi Lark `rec…`) nên chạy lại không trùng. Chuẩn hoá số phiếu (bỏ khoảng trắng, `BĐTV`↔`TV`
theo bảng alias), hạng mục theo file `scripts/legacy/hang-muc-map.json` người dùng xác nhận. Xuất báo
cáo đối soát Markdown + CSV.

**Trạng thái suy ra**: có ngày giao → `delivered`; còn lại → `approved`. Vật tư chữ tự do → 1 dòng
`free_text`, số lượng để trống.

**File đính kèm Lark**: lưu `lark_token` + đường dẫn; tải về Supabase Storage là bước tuỳ chọn khi có
quyền API Lark (không chặn việc nhập).

## R7. Kiểm thử

**Decision**: Vitest (unit: đánh số, quy đổi cây↔kg, chuyển trạng thái phía client, OOXML patcher);
pgTAP hoặc test SQL qua Supabase CLI local (RLS, hàm duyệt); Playwright (luồng chính trên viewport
360px). Test Excel so sánh: mọi phần zip không thuộc danh sách được sửa phải giống byte-for-byte với mẫu.

## R8. Giao diện & ngôn ngữ

**Decision**: Next.js App Router, Server Components + Server Actions; Tailwind CSS + shadcn/ui; toàn bộ
chuỗi tiếng Việt trong `src/lib/i18n/vi.ts` (một ngôn ngữ, không cần thư viện i18n). Ngày `dd/mm/yyyy`
qua `Intl.DateTimeFormat('vi-VN')`.

## R9. Thông báo

**Decision**: Thông báo trong app (bảng `notifications` + Supabase Realtime cho badge "Chờ tôi duyệt").
Email/Zalo để giai đoạn sau.
