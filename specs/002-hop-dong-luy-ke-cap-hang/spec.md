# Feature Specification: Hợp đồng NCC, lũy kế cấp hàng từ tracking, dashboard khối lượng & thông báo

**Feature Branch**: `002-hop-dong-luy-ke-cap-hang`

**Created**: 2026-11-29

**Status**: Draft

**Input**: User description: "Bổ sung cho app Quản lý văn phòng dự án (Long Phú 1): quản lý hợp đồng
NCC; nạp chi tiết từng lần cấp hàng (lần cấp thứ N) và lũy kế từ file tracking HSBN; dashboard so
khối lượng đã cấp với khối lượng hợp đồng/đơn đặt hàng; thông báo trong app."

## Clarifications

### Session 2026-11-29

- Q: Phạm vi 002? → A: Hợp đồng NCC; lần cấp hàng thứ N + lũy kế; dashboard khối lượng; thông báo
  trong app.
- Q: Khối lượng đã cấp lấy từ đâu? → A: Đồng bộ từ file tracking (bộ dữ liệu lũy kế dùng để lập
  HSTT/HSBN).
- Q: Chiều đồng bộ? → A: Tracking → app. File tracking là nguồn gốc; app không sửa số liệu cấp hàng.
- Q: "Lần cấp hàng thứ N" là gì? → A: Đã được lưu sẵn trong file tracking; app lấy nguyên giá trị đó,
  không tự đánh số.
- Q: Bên nhận hàng? → A: Công ty đề nghị hiện có trong app (Tư vấn / Viễn Đông / Miền Trung).
- Q: Hợp đồng có đơn giá không? → A: Không. Hợp đồng NCC thường là hợp đồng nguyên tắc; đơn giá theo
  từng đơn đặt hàng (đã có trong app).
- Q: Thông báo gửi cho ai? → A: Theo quyền hiện có: ai xem được NCC/công ty liên quan thì nhận;
  người dùng tự tắt loại thông báo không cần.
- Q: File tracking là file nào? → A: Thư mục `Du lieu luy ke` của dự án Long Phú (OneDrive): các
  file `tracking_bao_no_{TV,VD,MT}_vNN.csv`, `tracking_lan_cap_hang_thau_phu_vNN.csv`,
  `ncc_info_*.json`, `danh_muc_vat_tu_*.json`, `NCC_INDEX.json`; mỗi lần sửa lưu thành phiên bản
  `_vNN` mới.
- Q: App lấy dữ liệu bằng cách nào? → A: Người dùng tải lên thủ công (một file nén cả thư mục hoặc
  chọn nhiều file); app tự chọn phiên bản mới nhất của từng loại.
- Q: Có nạp giá trị tiền không? → A: Có. Nạp cả giá trị kỳ này/lũy kế từ tracking (chỉ đọc) để
  hiển thị giá trị báo nợ theo TV/VĐ/MT; hợp đồng vẫn không có đơn giá.
- Q: Có khởi tạo từ `ncc_info_*.json` không? → A: Có: bổ sung thông tin NCC đã có và tạo hợp đồng từ
  số/ngày ký, qua bước xem trước.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Nạp chi tiết cấp hàng từ file tracking (Priority: P1)

Cán bộ vật tư sau mỗi lần cập nhật dữ liệu tracking (lập xong HSBN đợt mới) nén thư mục
`Du lieu luy ke` (hoặc chọn các file cần thiết) và tải lên app. App tự chọn phiên bản mới nhất của
từng loại file, cho xem trước có bao nhiêu lần cấp mới, bao nhiêu lần cấp thay đổi số liệu, dòng nào không khớp danh mục
(NCC, công ty, vật tư lạ), rồi người dùng xác nhận mới ghi. Sau khi nạp, mỗi cặp NCC × công ty nhận
hiển thị danh sách các lần cấp (lần thứ N, đợt báo nợ, ngày, vật tư, khối lượng) và lũy kế.

**Why this priority**: Là nguồn số liệu cho dashboard, cảnh báo và cột lũy kế; thay cho việc nạp lại
toàn bộ lũy kế đầu kỳ mỗi lần như hiện nay.

**Independent Test**: Nạp file tracking mẫu gồm 3 NCC × 3 công ty; số lần cấp và lũy kế từng vật tư
hiển thị khớp 100% với file; nạp lại cùng file không thay đổi gì; nạp file đã thêm 1 đợt mới thì chỉ
thêm đúng các lần cấp của đợt đó.

**Acceptance Scenarios**:

1. **Given** file tracking hợp lệ, **When** tải lên, **Then** hiện xem trước: số lần cấp Thêm mới /
   Thay đổi / Không đổi / Không còn trong file, và các dòng không khớp danh mục kèm lý do; chưa ghi gì.
2. **Given** xem trước có NCC hoặc vật tư không khớp danh mục, **When** người dùng xác nhận, **Then**
   các dòng đó vẫn được lưu kèm tên gốc trong file và được đánh dấu "chưa khớp" để ghép sau.
3. **Given** một lần cấp đã nạp trước đây không còn trong file mới, **When** xác nhận, **Then** lần
   cấp đó được đánh dấu "không còn trong tracking" (không xóa), và có thông báo cho người nạp.
4. **Given** lỗi xảy ra giữa chừng khi ghi, **Then** không có dữ liệu nào được ghi dở dang.
5. **Given** mỗi lần nạp, **Then** nhật ký lưu người nạp, thời điểm, tên file, số dòng từng loại; tải
   lại được file gốc.

---

### User Story 2 - Quản lý hợp đồng NCC (Priority: P1)

Người có quyền tạo và cập nhật hợp đồng với NCC: số hợp đồng, loại (hợp đồng nguyên tắc / hợp đồng mua
bán / phụ lục), NCC, công ty ký hoặc áp dụng, ngày ký, hiệu lực từ – đến, file scan, và danh sách vật
tư kèm khối lượng hợp đồng (không bắt buộc). Không lưu đơn giá trong hợp đồng.

**Why this priority**: Cần để biết NCC nào được phép cấp vật tư nào, đến khi nào, và tổng khối lượng
được phép, làm căn cứ cảnh báo.

**Independent Test**: Tạo hợp đồng nguyên tắc với NCC A gồm 3 vật tư (1 vật tư có khối lượng); mở NCC A
thấy hợp đồng; gắn một đơn đặt hàng của NCC A vào hợp đồng; hợp đồng quá hạn tự chuyển "Hết hiệu lực".

**Acceptance Scenarios**:

1. **Given** đã có số hợp đồng `01/2026/HĐNT-BDCC`, **When** tạo hợp đồng khác cùng số, **Then** báo
   trùng và không lưu.
2. **Given** hợp đồng có phụ lục, **When** xem hợp đồng, **Then** thấy các phụ lục, và khối lượng hợp
   đồng của mỗi vật tư là tổng của hợp đồng gốc và các phụ lục còn hiệu lực.
3. **Given** tạo đơn đặt hàng cho NCC có hợp đồng còn hiệu lực, **When** lưu, **Then** đơn đặt hàng
   gắn được (không bắt buộc) với hợp đồng đó; trang hợp đồng liệt kê các đơn đặt hàng liên quan.
4. **Given** hủy hợp đồng, **Then** hợp đồng chuyển trạng thái "Đã hủy", không xóa hẳn; nhật ký ghi
   người và thời điểm.

---

### User Story 3 - Dashboard khối lượng (Priority: P2)

Người dùng mở trang tổng quan khối lượng để thấy theo dự án, NCC, công ty nhận, vật tư: lũy kế đã cấp
(theo tracking), khối lượng đã đặt (đơn đặt hàng), khối lượng hợp đồng, phần còn lại hoặc vượt; danh
sách hợp đồng sắp hết hạn; các lần cấp mới nạp gần đây. Bấm vào một con số thì xem được chi tiết các
lần cấp tạo nên con số đó. Xuất Excel theo bộ lọc.

**Why this priority**: Đem lại cái nhìn tổng hợp khi dữ liệu Story 1–2 đã có.

**Independent Test**: Với bộ dữ liệu mẫu, mọi con số trên dashboard và file Excel xuất ra khớp tính tay;
đổi bộ lọc NCC / công ty / thời gian thì số liệu đổi tương ứng.

**Acceptance Scenarios**:

1. **Given** chọn NCC A và vật tư X, **Then** thấy lũy kế đã cấp cho từng công ty TV / VĐ / MT, tổng
   khối lượng hợp đồng, tổng đã đặt, phần còn lại.
2. **Given** lũy kế đã cấp vượt khối lượng hợp đồng, **Then** dòng đó được tô cảnh báo.
3. **Given** người dùng chỉ có quyền xem công ty Viễn Đông, **Then** dashboard chỉ tính và hiển thị dữ
   liệu Viễn Đông.

---

### User Story 4 - Thông báo trong app (Priority: P2)

Người dùng thấy biểu tượng chuông với số thông báo chưa đọc. Bấm vào thông báo đi thẳng tới bản ghi
liên quan. Người dùng tự tắt các loại thông báo không cần trong trang cá nhân.

**Why this priority**: Giúp không bỏ sót việc cần xử lý, nhưng các chức năng chính vẫn dùng được khi
chưa có.

**Independent Test**: Tạo tình huống cho từng loại thông báo; đúng người (theo quyền) nhận, người không
có quyền không nhận; tắt một loại thì không còn nhận loại đó.

**Acceptance Scenarios**:

1. **Given** lần nạp tracking làm lũy kế một vật tư vượt khối lượng hợp đồng, **Then** những người xem
   được NCC/công ty đó nhận thông báo "Vượt khối lượng hợp đồng".
2. **Given** hợp đồng còn 30 ngày nữa hết hạn, **Then** người có quyền xem NCC đó nhận thông báo một lần.
3. **Given** có phiếu đề nghị chờ bước duyệt của người dùng, **Then** người đó nhận thông báo "Chờ duyệt".
4. **Given** đánh dấu đã đọc tất cả, **Then** số chưa đọc về 0.

---

### Edge Cases

- File tracking sai cấu trúc, thiếu trường bắt buộc, hoặc không phải file tracking → báo rõ và dừng.
- Cùng một lần cấp (NCC × công ty × lần thứ N) xuất hiện hai lần trong file với số liệu khác nhau →
  báo lỗi, không đoán.
- Số "lần cấp thứ N" trong tracking bị nhảy số hoặc trùng → vẫn nạp đúng như file, kèm cảnh báo để
  người dùng sửa ở tracking.
- Tên NCC/vật tư trong tracking viết khác danh mục (có/không dấu, khoảng trắng) → tự ghép theo mã nếu
  có, không có mã thì gợi ý và để người dùng xác nhận ghép một lần, các lần nạp sau tự nhớ.
- Lũy kế đầu kỳ đã nạp trước đây và chi tiết lần cấp từ tracking trùng giai đoạn → không cộng hai lần.
- Đơn vị tính trong tracking khác đơn vị trong danh mục (ví dụ kg / tấn với thép) → báo dòng không khớp,
  không tự quy đổi ngoài quy tắc quy đổi thép đã có trong app.
- Hợp đồng không ghi khối lượng → dashboard hiện "Không giới hạn" thay vì 0, không cảnh báo vượt.
- Lần cấp có vật tư không thuộc hợp đồng nào còn hiệu lực của NCC → đánh dấu "Ngoài hợp đồng".

## Requirements *(mandatory)*

### Functional Requirements

**Nạp từ tracking**

- **FR-001**: Hệ thống MUST nhận tải lên thủ công một file nén thư mục `Du lieu luy ke` hoặc nhiều file
  rời, và đọc các loại sau (bỏ qua file sao lưu `.bak_*`, thư mục `_luu_tru`, `_to_delete`):
  - `tracking_bao_no_{TV,VD,MT}_vNN.csv`: đợt, mã NCC, tên NCC, tên vật tư, ngày lập hồ sơ, khối lượng
    kỳ này/lũy kế, giá trị kỳ này/lũy kế — theo từng công ty nhận;
  - `tracking_lan_cap_hang_thau_phu_vNN.csv`: mã NCC, thầu phụ (TV/VD/MT), số đợt, số lần cấp trong
    đợt, lần cấp hàng lũy kế (N), số PĐN, ngày PĐN, ghi chú;
  - `danh_muc_vat_tu_<NCC>.json`: tên chuẩn, đơn vị tính, alias của vật tư theo NCC;
  - `ncc_info_<NCC>.json`: tên đầy đủ, địa chỉ, đại diện, mã số thuế, số và ngày ký hợp đồng, hạng mục;
  - `NCC_INDEX.json`: danh sách mã NCC và file tracking hiện hành.
- **FR-001a**: Với mỗi loại file, hệ thống MUST tự chọn phiên bản có hậu tố `_vNN` lớn nhất (file không
  hậu tố coi là v1); màn hình xem trước MUST ghi rõ phiên bản đã chọn để người dùng kiểm tra.
- **FR-001b**: Mã NCC trong tracking (ví dụ `AnNam`, `VinaSteel`) MUST được ghép một lần với NCC trong
  danh mục app và nhớ cho các lần nạp sau.
- **FR-001c**: Giá trị tiền (kỳ này/lũy kế) MUST được nạp nguyên như tracking, chỉ đọc, không tính lại.
- **FR-001d**: Từ `ncc_info_*.json`, hệ thống MUST đề xuất bổ sung thông tin cho NCC đã có (chỉ điền
  trường đang trống, không ghi đè dữ liệu đã nhập tay) và tạo hợp đồng từ số/ngày ký nếu chưa có; tất
  cả đi qua bước xem trước và chỉ ghi khi người dùng xác nhận.
- **FR-002**: Mỗi lần nạp MUST có bước xem trước (Thêm mới / Thay đổi / Không đổi / Không còn trong
  file / Không khớp danh mục), chỉ ghi khi người dùng xác nhận, ghi trọn vẹn hoặc không ghi gì.
- **FR-003**: Khóa nhận diện MUST là: lần cấp = NCC × công ty nhận × lần cấp thứ N; dòng báo nợ = đợt ×
  NCC × công ty nhận × vật tư; nạp lại cùng file MUST NOT tạo trùng.
- **FR-004**: Số liệu cấp hàng nạp từ tracking MUST chỉ đọc trong app; muốn sửa thì sửa ở tracking rồi
  nạp lại.
- **FR-005**: Hệ thống MUST lưu bảng ghép tên (NCC, vật tư) giữa tracking và danh mục, để các lần nạp sau
  tự ghép.
- **FR-006**: Lũy kế MUST tính nhất quán với lũy kế đầu kỳ hiện có: không cộng trùng phần đã có trong
  lũy kế đầu kỳ; cột lũy kế trên phiếu đề nghị dùng số liệu mới này.
- **FR-007**: Hệ thống MUST lưu nhật ký các lần nạp và cho tải lại file gốc.

**Hợp đồng NCC**

- **FR-008**: Hệ thống MUST quản lý hợp đồng: số hợp đồng (duy nhất), loại (hợp đồng nguyên tắc / hợp
  đồng mua bán / phụ lục của hợp đồng nào), NCC, công ty áp dụng (một hoặc nhiều trong TV/VĐ/MT), ngày
  ký, hiệu lực từ – đến, ghi chú, file scan đính kèm (xem trực tiếp như hồ sơ phiếu hiện có).
- **FR-009**: Mỗi hợp đồng MUST có danh sách vật tư (từ danh mục) kèm khối lượng hợp đồng không bắt buộc;
  MUST NOT có đơn giá.
- **FR-010**: Hệ thống MUST tự xác định trạng thái: Chưa hiệu lực / Còn hiệu lực / Sắp hết hạn (30 ngày)
  / Hết hiệu lực / Đã hủy.
- **FR-011**: Đơn đặt hàng MUST gắn được (không bắt buộc) với một hợp đồng còn hiệu lực của cùng NCC.
- **FR-012**: Hủy hợp đồng MUST là đánh dấu hủy, có người và thời điểm; mọi thay đổi ghi nhật ký.
- **FR-013**: Quyền xem/tạo/sửa/hủy hợp đồng MUST được thêm vào hệ thống phân quyền hiện có.

**Dashboard khối lượng**

- **FR-014**: Hệ thống MUST có trang tổng quan khối lượng theo NCC × công ty nhận × vật tư: lũy kế đã
  cấp, đã đặt hàng, khối lượng hợp đồng, còn lại / vượt; kèm giá trị báo nợ kỳ này / lũy kế theo
  TV / VĐ / MT lấy từ tracking.
- **FR-015**: Trang MUST lọc theo NCC, công ty, vật tư, hợp đồng, khoảng thời gian (khối lượng trong kỳ
  và lũy kế đến cuối kỳ), và xem được chi tiết từng lần cấp tạo nên mỗi con số.
- **FR-016**: Trang MUST có mục hợp đồng sắp hết hạn và các lần cấp mới nạp gần đây.
- **FR-017**: Mọi số liệu MUST tôn trọng phạm vi quyền xem công ty của người dùng; xuất Excel khớp với
  màn hình.

**Thông báo**

- **FR-018**: Hệ thống MUST có thông báo trong app cho: vượt khối lượng hợp đồng, cấp vật tư ngoài hợp
  đồng, hợp đồng sắp hết hạn (một lần cho mỗi hợp đồng), phiếu chờ người dùng duyệt, kết quả nạp tracking.
- **FR-019**: Người nhận MUST xác định theo quyền hiện có (xem được NCC/công ty/phiếu liên quan).
- **FR-020**: Người dùng MUST xem được số chưa đọc, danh sách thông báo, đánh dấu đã đọc, và tự tắt/bật
  từng loại thông báo.
- **FR-021**: Không gửi email hay tin nhắn ngoài app.

### Key Entities *(include if feature involves data)*

- **Hợp đồng NCC**: số hợp đồng, loại, NCC, các công ty áp dụng, thời hạn, trạng thái, file scan; phụ lục
  là hợp đồng con tham chiếu hợp đồng gốc.
- **Dòng vật tư hợp đồng**: vật tư kèm khối lượng hợp đồng (có thể trống).
- **Lần cấp hàng (từ tracking)**: NCC × công ty nhận × lần thứ N, đợt báo nợ, ngày; gồm các **dòng cấp
  hàng** (vật tư, đơn vị, khối lượng); trạng thái khớp danh mục, còn/không còn trong tracking.
- **Lần nạp tracking**: người, thời điểm, file, kết quả.
- **Bảng ghép tên**: tên NCC/vật tư trong tracking ↔ bản ghi danh mục.
- **Thông báo** và **Cài đặt thông báo của người dùng**.
- Thực thể có sẵn được dùng lại: NCC, vật tư, công ty (TV/VĐ/MT), đơn đặt hàng, lũy kế đầu kỳ, quyền.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Nạp một file tracking đầy đủ của dự án hoàn tất bước xem trước trong dưới 30 giây.
- **SC-002**: Số lần cấp, khối lượng và giá trị lũy kế theo NCC × công ty × vật tư trong app khớp 100%
  với các file tracking phiên bản mới nhất.
- **SC-003**: Nạp lại cùng file tracking tạo 0 thay đổi.
- **SC-004**: Từ trang tổng quan, người dùng trả lời được "NCC A đã cấp vật tư X cho Viễn Đông bao nhiêu,
  còn bao nhiêu theo hợp đồng" trong dưới 30 giây.
- **SC-005**: 100% trường hợp vượt khối lượng hợp đồng sau khi nạp đều sinh thông báo cho đúng người.
- **SC-006**: Sau lần ghép tên đầu tiên, các lần nạp sau có ít nhất 95% dòng tự ghép không cần thao tác.

## Assumptions

- File tracking tiếp tục được cập nhật ngoài app (quy trình lập HSTT/HSBN hiện tại, theo CLAUDE.md và
  `Quy trinh kiem tra HSTT-HSBN.md` của workspace Long Phú); app chỉ đọc, không bao giờ sửa file gốc.
- Tracking không chứa đơn giá hợp đồng; giá trị tiền chỉ là số đã chốt trong HSBN.
- Bên nhận hàng là 3 công ty đề nghị hiện có; không thêm danh mục thầu phụ riêng.
- Hợp đồng không lưu đơn giá; bảng đơn giá NCC × vật tư hiện có giữ nguyên, không thuộc phạm vi 002.
- Tính năng nạp lũy kế đầu kỳ hiện có vẫn giữ để dùng cho số liệu trước thời điểm có chi tiết lần cấp.
- Khoảng "sắp hết hạn" mặc định 30 ngày, Quản trị chỉnh được.
- Ngoài phạm vi 002: lập HSTT/HSBN trong app, ghi ngược dữ liệu vào tracking, tự động đồng bộ
  OneDrive/NAS, phê duyệt hợp đồng, gửi email/Zalo, dữ liệu thuê xe/nhiên liệu.
