# Feature Specification: Quản lý phiếu đề nghị vật tư

**Feature Branch**: `claude/project-thread-i89h2r`

**Created**: 2026-11-28

**Status**: Draft

**Input**: User description: "App quản lý phiếu đề nghị (PĐN) vật tư dự án Long Phú 1, dựa trên phần
"Phiếu đề nghị" của artifact hiện có: lập/sửa/huỷ phiếu theo công ty đề nghị (TV/VD/MT), có dòng vật tư
chi tiết, đánh số tự động, quy trình duyệt và trạng thái, đính kèm và xem trước file theo 5 loại hồ sơ,
liên kết đơn đặt hàng, tìm/lọc, xuất Excel theo mẫu, nhập 296 phiếu cũ từ Lark Base."

## Bối cảnh: hiện trạng từ artifact đang dùng

Phần "Phiếu đề nghị" trong artifact "Quản lý thanh toán, phiếu đề nghị & kho Long Phú" hiện có:

- 296 phiếu (23/03/2026 → 09/10/2026), chụp từ Lark Base ngày 12/10/2026; phiếu mới thêm trên web
  được lưu riêng và chồng lên bản chụp.
- Mỗi phiếu chỉ có 8 trường: mã bản ghi, số phiếu, ngày đề nghị, vật tư (một ô chữ tự do), hạng mục,
  công ty đề nghị (TV 140 · VD 132 · MT 24), ngày dự kiến, ngày giao hàng.
- File đính kèm theo 5 loại: Phiếu đề nghị, Phiếu giao hàng, Đề nghị TT NCC, Hồ sơ TT, Hồ sơ báo nợ.
  File cũ nằm trên Lark, file mới tải lên web.
- Lọc theo công ty, có/không file, tháng; tìm theo số phiếu, vật tư, hạng mục; xuất Excel danh sách;
  nút "Đặt hàng" tạo đơn đặt hàng gắn với phiếu.

Những điểm còn thiếu mà tính năng này giải quyết:

1. **Không có trạng thái/duyệt**: không biết phiếu nào đã duyệt, đã đặt hàng, đã giao đủ.
2. **Vật tư là chữ tự do**: không có số lượng, đơn vị, không gắn danh mục vật tư, nên không đối chiếu
   được với đơn đặt hàng và nhập kho.
3. **Số phiếu không thống nhất**: "01/TV", "127/ TV", "111/ BĐVĐ" do gõ tay; dễ trùng hoặc sót số.
4. **Hạng mục không chuẩn hoá**: "Nhà PHB mương cáp" và "Mương cáp, nhà PHB"; "đúc sẵn"/"đúc sẳn";
   10 phiếu bỏ trống.
5. **Dữ liệu cũ đóng băng** ở bản chụp 12/10/2026, không có nhật ký ai sửa gì.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Lập và tra cứu phiếu đề nghị (Priority: P1)

Cán bộ vật tư của một công ty đề nghị (Tư vấn, Viễn Đông, Miền Trung) lập phiếu mới: chọn công ty,
hạng mục, nhập các dòng vật tư (tên, đơn vị, số lượng, ngày cần), ghi chú. Hệ thống tự cấp số phiếu
tiếp theo của công ty đó. Mọi người tìm lại phiếu theo số, vật tư, hạng mục, tháng, công ty.

**Why this priority**: Đây là việc hằng ngày; không có nó thì không có dữ liệu cho các bước sau.

**Independent Test**: Lập 3 phiếu cho 3 công ty, kiểm tra số phiếu cấp đúng, tìm lại được từng phiếu
bằng ô tìm kiếm và bộ lọc.

**Acceptance Scenarios**:

1. **Given** phiếu cuối của Tư vấn là 127/TV, **When** lập phiếu mới cho Tư vấn, **Then** số đề xuất là
   128/TV và không thể lưu nếu số bị trùng.
2. **Given** phiếu có 3 dòng vật tư, **When** lưu, **Then** mỗi dòng giữ tên, đơn vị, số lượng; dòng
   chọn từ danh mục tự điền đơn vị.
3. **Given** 300 phiếu, **When** gõ "uPVC" vào ô tìm, **Then** chỉ hiện các phiếu có vật tư chứa "uPVC".
4. **Given** bộ lọc "Viễn Đông" + "Tháng 10/2026", **When** áp dụng, **Then** chỉ hiện phiếu của VD
   có ngày đề nghị trong tháng 10/2026.

---

### User Story 2 - Duyệt phiếu và theo dõi trạng thái (Priority: P1)

Quy trình duyệt được quản trị cấu hình như intranet nội bộ: một quy trình gồm nhiều bước theo thứ tự,
mỗi bước gán cho một vai trò hoặc người cụ thể, áp dụng theo công ty đề nghị và loại phiếu (Thép / Khác).
Quy trình mặc định lấy theo khối chữ ký trên mẫu phiếu của BDCC:
Người đề nghị → Chỉ huy trưởng đơn vị → BĐH dự án / Bộ phận vật tư (xác nhận) → Phòng Xây lắp TCT
(ý kiến) → Phòng Kinh doanh TCT → Phó Tổng giám đốc phụ trách.

Phiếu đi qua các trạng thái: Nháp → Đang duyệt (bước k/n) → Đã duyệt → Đã đặt hàng → Đã giao đủ, hoặc
Bị trả lại (kèm lý do, quay về Nháp để sửa) và Đã huỷ. Ở mỗi bước, người duyệt có thể sửa cột
"Duyệt" (số lượng duyệt) của từng dòng, không vượt số "Yêu cầu". Người duyệt thấy danh sách phiếu đang
chờ mình; danh sách phiếu hiện trạng thái và bước hiện tại, lọc được theo trạng thái.

**Why this priority**: Đây là khoảng trống lớn nhất của hiện trạng; người dùng cần biết phiếu đang ở đâu.

**Independent Test**: Gửi duyệt một phiếu, duyệt bằng tài khoản người duyệt, kiểm tra trạng thái và
nhật ký thay đổi.

**Acceptance Scenarios**:

1. **Given** phiếu Nháp, **When** người lập bấm "Gửi duyệt", **Then** phiếu chuyển sang bước duyệt
   đầu tiên của quy trình áp dụng và người lập không sửa được nội dung nữa.
2. **Given** quy trình 3 bước, **When** bước 1 duyệt, **Then** phiếu chuyển sang bước 2 và chỉ người
   được gán bước 2 thấy nút duyệt; khi bước cuối duyệt, phiếu thành Đã duyệt.
3. **Given** dòng yêu cầu 300 mét, **When** người duyệt nhập Duyệt = 250, **Then** số duyệt được lưu,
   ghi nhật ký, và đơn đặt hàng sau đó lấy 250 làm trần.
4. **Given** quản trị thêm một bước vào quy trình, **Then** chỉ phiếu gửi duyệt sau thời điểm đó dùng
   quy trình mới; phiếu đang duyệt giữ quy trình cũ.
5. **Given** phiếu đang duyệt, **When** người duyệt "Trả lại" với lý do, **Then** phiếu về Nháp, lý do
   hiện trên phiếu và trong nhật ký.
6. **Given** phiếu đã duyệt và mọi đơn đặt hàng liên kết đã nhập kho đủ số lượng, **Then** phiếu tự
   chuyển Đã giao đủ.
7. **Given** bất kỳ thay đổi nào, **Then** nhật ký ghi người, thời điểm, giá trị cũ và mới.

---

### User Story 3 - Nhập 296 phiếu cũ từ Lark Base (Priority: P1)

Quản trị nhập toàn bộ phiếu cũ (dữ liệu bản chụp Lark và các phiếu/sửa đổi đã làm trên web) vào hệ
thống mới, kèm liên kết file đính kèm. Phiếu cũ có trạng thái mặc định suy ra từ dữ liệu (có ngày giao
→ Đã giao đủ, còn lại → Đã duyệt), vật tư chữ tự do được giữ nguyên thành một dòng.

**Why this priority**: Không có dữ liệu cũ thì người dùng phải dùng song song hai hệ thống.

**Independent Test**: Chạy nhập, so sánh số phiếu theo công ty và theo tháng với nguồn.

**Acceptance Scenarios**:

1. **Given** nguồn có 296 phiếu (TV 140, VD 132, MT 24), **When** nhập xong, **Then** báo cáo đối soát
   ghi đúng 296 phiếu và đúng số theo công ty; phiếu lỗi được liệt kê riêng, không bị bỏ qua im lặng.
2. **Given** số phiếu "127/ TV", **When** nhập, **Then** số được chuẩn hoá thành "127/TV" và vẫn giữ
   số gốc để tra cứu.
3. **Given** hạng mục viết khác nhau cho cùng một hạng mục, **When** nhập, **Then** chúng được gộp theo
   bảng ánh xạ hạng mục do quản trị xác nhận.
4. **Given** nhập lại lần hai, **Then** không tạo phiếu trùng.

---

### User Story 4 - Đính kèm và xem trước hồ sơ (Priority: P2)

Mỗi phiếu có 5 ngăn hồ sơ: Phiếu đề nghị, Phiếu giao hàng, Đề nghị TT NCC, Hồ sơ TT, Hồ sơ báo nợ.
Người dùng tải file (PDF, ảnh) vào đúng ngăn, xem trước ngay trong app, tải về, xoá (đánh dấu huỷ).
Bộ lọc "Chưa có file phiếu đề nghị" giúp tìm phiếu thiếu hồ sơ.

**Why this priority**: Đã có trong hiện trạng; cần giữ, nhưng sau khi luồng phiếu chính chạy được.

**Independent Test**: Tải một PDF và một ảnh vào hai ngăn khác nhau, xem trước, lọc phiếu thiếu file.

**Acceptance Scenarios**:

1. **Given** phiếu chưa có file, **When** tải PDF vào ngăn "Phiếu đề nghị", **Then** file hiện trong ngăn
   đó và xem trước được trên điện thoại.
2. **Given** file vượt giới hạn dung lượng, **Then** báo lỗi tiếng Việt nêu giới hạn, không tải lên.

---

### User Story 5 - Liên kết đơn đặt hàng (Priority: P2)

Từ phiếu đã duyệt, người dùng tạo đơn đặt hàng cho một nhà cung cấp, chọn các dòng vật tư và số lượng
đặt. Một phiếu có thể có nhiều đơn; phiếu hiển thị số lượng đã đặt và đã nhận cho từng dòng.

**Why this priority**: Nối phiếu với mua hàng và kho, nhưng cần US1–US2 trước.

**Independent Test**: Tạo hai đơn cho hai NCC từ một phiếu, kiểm tra số lượng còn phải đặt.

**Acceptance Scenarios**:

1. **Given** dòng "Thép D16, 10 tấn", **When** tạo đơn 6 tấn, **Then** phiếu hiện "đã đặt 6/10".
2. **Given** tổng đặt vượt số đề nghị, **Then** hệ thống cảnh báo và yêu cầu xác nhận.

---

### User Story 6 - Xuất Excel (Priority: P3)

Xuất danh sách phiếu theo bộ lọc đang chọn ra Excel, và xuất một phiếu ra file theo đúng mẫu của loại
phiếu, giữ nguyên định dạng mẫu, lưu thành file mới. Có hai mẫu (lưu tại `templates/excel/`):

- **Mẫu Thép** ("PHIẾU ĐỀ NGHỊ CẤP VẬT TƯ"): mỗi dòng thép có SL thiết kế (tấn), quy cách (chiều dài
  cây, md), đơn trọng (kg/m), các lần cấp trước (cây, kg), KL cấp đến hết kỳ trước, số lượng kỳ này
  Yêu cầu / Duyệt (cây, kg = cây × đơn trọng × chiều dài), tồn kho, luỹ kế đã cấp và đề xuất, tỉ lệ %,
  nhãn hiệu/quy cách, mục đích sử dụng, ngày đề nghị cấp. Đầu phiếu có "Gói thầu".
- **Mẫu Khác** ("PHIẾU ĐỀ NGHỊ CẤP CÔNG CỤ DỤNG CỤ/ THIẾT BỊ/ VẬT TƯ"): mỗi dòng có tên, ĐVT, số lượng
  Yêu cầu / Duyệt, nhãn hiệu/quy cách/thông số, mục đích sử dụng, ngày đề nghị cấp. Đầu phiếu có "Hạng mục".

Cả hai mẫu có số phiếu, "Lần … - Tháng …", kính gửi, người đề nghị, chức vụ, dự án, địa điểm giao hàng,
người nhận hàng, công ty được báo nợ/phân bổ, và khối chữ ký.

**Why this priority**: Phục vụ báo cáo và in ký; đã có bản đơn giản trong hiện trạng.

**Independent Test**: Xuất một phiếu 5 dòng theo mẫu, mở bằng Excel, so định dạng với mẫu gốc.

**Acceptance Scenarios**:

1. **Given** bộ lọc "Tư vấn, tháng 09/2026", **When** xuất danh sách, **Then** file chỉ chứa các phiếu đó.
2. **Given** mẫu phiếu có ô ký, viền, công thức, vùng in và hàng tiêu đề lặp lại, **When** xuất,
   **Then** các yếu tố này giữ nguyên, dữ liệu chỉ được ghi vào các ô quy định trong cấu hình.
3. **Given** phiếu Thép 12 dòng trong khi mẫu có 11 dòng, **When** xuất, **Then** hàng được chèn thêm
   cùng định dạng và công thức của dòng mẫu, khối chữ ký dịch xuống, không đè dữ liệu.
4. **Given** phiếu loại Khác, **When** xuất, **Then** dùng mẫu Khác; phiếu loại Thép dùng mẫu Thép.

---

### Edge Cases

- Hai người lập phiếu cùng công ty cùng lúc: số phiếu không được trùng; người thứ hai nhận số kế tiếp.
- Phiếu đã có đơn đặt hàng thì không được huỷ; phải huỷ đơn trước.
- Phiếu cũ không có hạng mục (10 phiếu): nhập với hạng mục "Chưa phân loại" và có bộ lọc để bổ sung.
- File Lark cũ không tải được: phiếu vẫn nhập, file đánh dấu "chỉ có trên Lark" kèm đường dẫn.
- Mất mạng khi đang lập phiếu: nội dung nhập dở được giữ lại trên máy và báo chưa lưu.
- Ngày dự kiến sớm hơn ngày đề nghị: cảnh báo, không chặn.
- Người được gán một bước duyệt nghỉ việc hoặc vắng: quản trị chuyển bước cho người khác hoặc gán
  người thay thế; nhật ký ghi lại.
- Không tìm thấy quy trình áp dụng cho công ty/loại phiếu: không cho gửi duyệt, báo quản trị cấu hình.
- Luỹ kế thép kỳ trước chưa có (phiếu đầu tiên của một mã thép): luỹ kế trước = 0.
- Mẫu Thép có các ô gộp dọc cho cả khối dòng (SL thiết kế, tỉ lệ %, mục đích, ngày): một giá trị cho cả phiếu.

## Requirements *(mandatory)*

### Functional Requirements

**Phiếu đề nghị**

- **FR-001**: Hệ thống MUST cho phép lập, sửa (khi ở Nháp), gửi duyệt, huỷ phiếu đề nghị.
- **FR-002**: Mỗi phiếu MUST có: loại phiếu (Thép / Khác), số phiếu, lần đề nghị trong tháng, ngày đề
  nghị, công ty đề nghị, hạng mục hoặc gói thầu, người đề nghị và chức vụ, nơi nhận (kính gửi), địa điểm
  giao hàng, người nhận hàng, công ty được báo nợ/phân bổ, ngày cần hàng dự kiến, ngày giao hàng thực tế,
  ghi chú, trạng thái, và một hoặc nhiều dòng vật tư.
- **FR-003**: Mỗi dòng vật tư MUST có tên vật tư, đơn vị tính, số lượng Yêu cầu, số lượng Duyệt, nhãn
  hiệu/quy cách/thông số, mục đích sử dụng, ngày đề nghị cấp; MAY chọn từ danh mục vật tư (tự điền mã,
  đơn vị) hoặc nhập tên tự do.
- **FR-003a**: Dòng của phiếu Thép MUST có thêm SL thiết kế (tấn), chiều dài cây (md), đơn trọng (kg/m),
  tồn kho (cây, kg); số cây và số kg MUST nhập theo cây và tự quy đổi kg = cây × đơn trọng × chiều dài,
  làm tròn đến kg.
- **FR-003b**: Với phiếu Thép, hệ thống MUST tự tính "KL cấp đến CT hết kỳ trước" và "KL đã cấp và đề
  xuất đến hết kỳ này" theo từng mã thép, công ty và gói thầu, từ các phiếu đã duyệt trước đó, cùng tỉ
  lệ % so với SL thiết kế.
- **FR-004**: Số phiếu MUST tự đề xuất theo quy tắc `<số thứ tự>/<ký hiệu công ty>` riêng cho từng công
  ty, cho phép sửa tay, và MUST không trùng trong cùng công ty.
- **FR-005**: Danh mục công ty đề nghị, hạng mục, ký hiệu số phiếu MUST quản lý được trong app, không cần
  sửa code.

**Duyệt và trạng thái**

- **FR-006**: Phiếu MUST có trạng thái: Nháp, Đang duyệt (kèm bước hiện tại), Đã duyệt, Bị trả lại,
  Đã đặt hàng, Đã giao đủ, Đã huỷ; chỉ cho phép các chuyển đổi mô tả ở User Story 2.
- **FR-007**: Quản trị MUST cấu hình được quy trình duyệt trong app: số bước, thứ tự, tên bước, người
  hoặc vai trò được duyệt ở mỗi bước, bước nào được sửa số lượng Duyệt, bước nào chỉ ghi ý kiến; mỗi quy
  trình áp dụng theo công ty đề nghị và loại phiếu.
- **FR-007a**: Mỗi lần duyệt, trả lại hoặc ghi ý kiến MUST lưu người, thời điểm, ý kiến; khối chữ ký
  khi xuất Excel lấy tên người đã duyệt tương ứng.
- **FR-007b**: Người duyệt MUST thấy danh sách "Chờ tôi duyệt" và nhận thông báo trong app khi có phiếu
  mới đến bước của mình.
- **FR-008**: Trạng thái Đã đặt hàng và Đã giao đủ MUST tự cập nhật từ đơn đặt hàng và nhập kho liên kết.
- **FR-009**: Hệ thống MUST ghi nhật ký mọi tạo/sửa/đổi trạng thái/huỷ (người, thời điểm, cũ → mới)
  và hiển thị trên từng phiếu.

**Hồ sơ đính kèm**

- **FR-010**: Mỗi phiếu MUST có 5 ngăn hồ sơ: Phiếu đề nghị, Phiếu giao hàng, Đề nghị TT NCC, Hồ sơ TT,
  Hồ sơ báo nợ; mỗi ngăn chứa nhiều file.
- **FR-011**: File PDF và ảnh MUST xem trước được trong app; giới hạn dung lượng MUST cấu hình được
  (mặc định 20 MB/file).

**Tra cứu và báo cáo**

- **FR-012**: Người dùng MUST tìm được phiếu theo số phiếu, tên vật tư, hạng mục, ghi chú; lọc theo công
  ty, trạng thái, hạng mục, tháng, có/không file phiếu đề nghị.
- **FR-013**: Trang tổng quan MUST hiện số phiếu theo trạng thái và theo công ty, số phiếu thiếu file.
- **FR-014**: Người dùng MUST xuất danh sách theo bộ lọc hiện tại ra Excel.
- **FR-015**: Người dùng MUST xuất một phiếu ra Excel theo mẫu của loại phiếu (Mẫu Thép hoặc Mẫu Khác),
  giữ nguyên định dạng, công thức, ô gộp, vùng in và hàng tiêu đề lặp lại; toạ độ ô ghi dữ liệu nằm
  trong file cấu hình riêng cho từng mẫu; file xuất lưu thành file mới.
- **FR-015a**: Khi số dòng vật tư nhiều hơn số dòng có sẵn của mẫu, hệ thống MUST chèn dòng mới theo
  định dạng và công thức của dòng mẫu và dịch phần chân phiếu xuống.
- **FR-015b**: Quản trị MUST thay được file mẫu (phiên bản mới) mà không sửa code.

**Đơn đặt hàng**

- **FR-016**: Từ phiếu Đã duyệt, người dùng MUST tạo được một hoặc nhiều đơn đặt hàng, mỗi đơn cho một
  nhà cung cấp, chọn dòng và số lượng đặt.
- **FR-017**: Phiếu MUST hiện số lượng đã đặt / đã nhận cho từng dòng; cảnh báo khi đặt vượt số đề nghị.

**Dữ liệu cũ**

- **FR-018**: Hệ thống MUST nhập được toàn bộ phiếu từ bản chụp Lark Base và dữ liệu web hiện có
  (bao gồm sửa đổi, phiếu thêm mới, phiếu đã xoá, liên kết file), không tạo trùng khi chạy lại.
- **FR-019**: Quá trình nhập MUST xuất báo cáo đối soát: tổng số phiếu theo công ty và theo tháng ở nguồn
  và đích, danh sách phiếu lỗi kèm lý do.
- **FR-020**: Hệ thống MUST chuẩn hoá số phiếu và hạng mục khi nhập, giữ giá trị gốc để tra cứu.

**Người dùng**

- **FR-021**: Hệ thống MUST yêu cầu đăng nhập; mỗi người dùng thuộc một đơn vị (Tư vấn, Viễn Đông,
  Miền Trung, hoặc BDCC/BĐH dự án) và có một hoặc nhiều vai trò: Người xem, Người lập phiếu, Người duyệt,
  Quản trị.
- **FR-022**: Dữ liệu MUST phân quyền theo đơn vị: người dùng của một công ty chỉ thấy và thao tác phiếu
  của công ty mình; người dùng BDCC/BĐH và các phòng TCT thấy phiếu của mọi công ty theo vai trò; người
  duyệt luôn thấy phiếu đang ở bước của mình.
- **FR-023**: Quản trị MUST quản lý được người dùng trong app: tạo, khoá, gán đơn vị, gán vai trò.

### Key Entities

- **Phiếu đề nghị**: chứng từ yêu cầu vật tư; số phiếu, ngày, công ty, hạng mục, trạng thái, người lập,
  ngày dự kiến, ngày giao, ghi chú, số phiếu gốc (nếu nhập từ Lark).
- **Dòng vật tư**: thuộc một phiếu; vật tư (từ danh mục hoặc tên tự do), đơn vị, số Yêu cầu, số Duyệt,
  quy cách, mục đích, ngày cần, số đã đặt, số đã nhận; với Thép thêm SL thiết kế, chiều dài, đơn trọng,
  tồn kho, số cây/kg.
- **Mẫu phiếu**: loại phiếu (Thép / Khác), file mẫu, phiên bản, bản đồ ô ghi dữ liệu.
- **Quy trình duyệt**: áp dụng cho công ty + loại phiếu; các bước có thứ tự, người/vai trò, quyền sửa
  số Duyệt; phiên bản.
- **Lượt duyệt**: phiếu, bước, người, hành động (duyệt / trả lại / ý kiến), ý kiến, thời điểm.
- **Công ty đề nghị**: Tư vấn (TV/BĐTV), Viễn Đông (VD/BĐVĐ), Miền Trung (MT/BĐMT); ký hiệu dùng trong số phiếu.
- **Hạng mục**: Early Work, Gói thầu T8, Power House, Mương cáp – nhà PHB, Bê tông đúc sẵn, Pipe Racks…
- **Hồ sơ đính kèm**: file thuộc một phiếu và một trong 5 ngăn; nguồn (Lark/app), người tải, thời điểm.
- **Đơn đặt hàng**: gắn một phiếu và một nhà cung cấp; các dòng đặt tham chiếu dòng vật tư của phiếu.
- **Nhật ký thay đổi**: ai, khi nào, đối tượng, giá trị cũ → mới.
- **Người dùng**: đơn vị, vai trò, trạng thái hoạt động.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Lập một phiếu 5 dòng vật tư mất dưới 3 phút trên điện thoại.
- **SC-002**: 100% số phiếu (296) và số theo từng công ty khớp nguồn sau khi nhập dữ liệu cũ.
- **SC-003**: Không có hai phiếu trùng số trong cùng công ty.
- **SC-004**: Tìm một phiếu bất kỳ bằng số phiếu hoặc tên vật tư ra kết quả trong dưới 2 giây với
  1.000 phiếu.
- **SC-005**: Người dùng trả lời được "phiếu X đang ở bước nào" trong tối đa 3 lần chạm.
- **SC-008**: Quản trị thêm hoặc sửa một bước duyệt trong dưới 5 phút, không cần lập trình viên.
- **SC-009**: Người dùng của một công ty không xem được bất kỳ phiếu nào của công ty khác (kiểm thử
  với 100% phiếu).
- **SC-006**: File Excel theo mẫu mở ra giữ nguyên 100% định dạng, công thức, vùng in của mẫu gốc.
- **SC-007**: Sau 1 tháng dùng, không còn phải tra Lark Base để biết trạng thái phiếu.

## Assumptions

- Phạm vi là phân hệ Phiếu đề nghị và phần nối sang Đơn đặt hàng. Thanh toán/báo nợ, kho, danh mục vật
  tư và giấy vào cổng ở artifact hiện có nằm ngoài phạm vi spec này, nhưng danh mục vật tư và nhà cung
  cấp được dùng lại làm dữ liệu tham chiếu.
- Lark Base thôi là nơi nhập phiếu sau khi chuyển; không đồng bộ hai chiều.
- Người dùng có kết nối mạng ở công trường; chỉ cần giữ bản nháp khi mất mạng ngắn.
- Số người dùng dưới 50, số phiếu dưới 5.000 trong vòng đời dự án.
- Nền tảng: web app riêng, mã nguồn trong repo Material-project (người dùng chọn ngày 2026-11-28);
  công nghệ cụ thể chốt ở bước plan.
