<!--
Sync Impact Report
- Version change: (template) → 1.0.0
- Principles defined: I. Tiếng Việt & nghiệp vụ BDCC trước tiên; II. Toàn vẹn dữ liệu & lịch sử;
  III. Bảo toàn mẫu biểu Excel; IV. Cấu hình tách khỏi logic; V. Kiểm thử trước khi giao;
  VI. Đơn giản, dùng được trên điện thoại
- Added sections: Ràng buộc bổ sung; Quy trình phát triển; Governance
- Removed sections: none
- Deferred TODOs: none
-->

# Material Project Constitution

## Core Principles

### I. Tiếng Việt & nghiệp vụ BDCC trước tiên

- Mọi giao diện, thông báo lỗi, tên cột xuất file MUST bằng tiếng Việt có dấu.
- Thuật ngữ MUST theo cách BDCC đang dùng tại dự án Long Phú 1: phiếu đề nghị (PĐN),
  đơn đặt hàng, nhà cung cấp (NCC), công ty đề nghị (Tư vấn / Viễn Đông / Miền Trung),
  hạng mục, HSTT, HSBN.
- Định dạng ngày hiển thị MUST là `dd/mm/yyyy`; số tiền dùng dấu chấm phân tách hàng nghìn.

Lý do: người dùng là cán bộ vật tư, kế toán công trường; sai thuật ngữ gây hiểu nhầm chứng từ.

### II. Toàn vẹn dữ liệu & lịch sử thay đổi (NON-NEGOTIABLE)

- Mỗi phiếu MUST có định danh duy nhất; số phiếu MUST không trùng trong cùng công ty đề nghị.
- Không xoá cứng chứng từ: thao tác xoá MUST là đánh dấu huỷ, có người và thời điểm thực hiện.
- Mọi tạo, sửa, đổi trạng thái MUST ghi nhật ký (ai, lúc nào, giá trị cũ → mới).
- Dữ liệu nhập từ nguồn cũ (Lark Base, artifact hiện có) MUST đối soát được số lượng
  trước và sau khi chuyển.

Lý do: phiếu đề nghị là căn cứ đặt hàng, thanh toán và báo nợ; mất dấu vết là rủi ro tài chính.

### III. Bảo toàn mẫu biểu Excel

- Xuất file theo mẫu MUST chỉ ghi vào ô/vùng đã chỉ định, giữ nguyên định dạng, công thức,
  vùng in và biểu đồ có sẵn trong mẫu.
- File xuất MUST lưu thành file mới (vd hậu tố `_updated.xlsx`), không ghi đè mẫu gốc.
- Dùng thư viện giữ định dạng (openpyxl phía Python, ExcelJS/SheetJS phía web);
  không dùng công cụ làm mất style như pandas cho việc điền mẫu.

Lý do: mẫu biểu của BDCC đã được duyệt định dạng; sai lệch khiến hồ sơ bị trả lại.

### IV. Cấu hình tách khỏi logic

- Đường dẫn, tên sheet, toạ độ ô, danh mục công ty, hạng mục, trạng thái, quy tắc đánh số
  MUST nằm trong file cấu hình hoặc bảng danh mục, không viết cứng trong code xử lý.
- Thay đổi danh mục (thêm hạng mục, thêm công ty) MUST làm được mà không sửa code.

Lý do: dự án và quy trình thay đổi thường xuyên; người dùng cần tự chỉnh được.

### V. Kiểm thử trước khi giao

- Mỗi user story MUST có tiêu chí chấp nhận kiểm thử được và ít nhất một test tự động
  cho luồng chính trước khi coi là xong.
- Logic đánh số phiếu, chuyển trạng thái, nhập dữ liệu cũ và xuất Excel MUST có unit test.
- Lỗi đầu vào (file không tồn tại, sai tên sheet, file bị khoá, dữ liệu thiếu) MUST được bắt
  và báo bằng thông điệp tiếng Việt dễ hiểu, không làm hỏng dữ liệu đã có.

Lý do: người dùng không đọc được stack trace; lỗi im lặng làm sai chứng từ.

### VI. Đơn giản, dùng được trên điện thoại

- Giao diện MUST dùng được ở chiều rộng 360px, không cuộn ngang trang.
- Ưu tiên ít màn hình, ít bước; tính năng mới MUST chứng minh được nhu cầu thực (YAGNI).
- Thao tác thường dùng (tìm phiếu, xem file đính kèm, đổi trạng thái) MUST làm được trong
  tối đa 3 lần chạm.

Lý do: cán bộ hiện trường dùng điện thoại là chính.

## Ràng buộc bổ sung

- Phân quyền tối thiểu: người xem, người lập phiếu, người duyệt, quản trị.
- File đính kèm (PDF, ảnh) MUST xem trước được ngay trong app; giới hạn dung lượng MUST cấu hình được.
- Không lưu thông tin bí mật (khoá API, mật khẩu) trong repo.

## Quy trình phát triển

- Mỗi tính năng đi theo Spec Kit: specify → (clarify) → plan → tasks → implement.
- Mỗi thay đổi MUST qua pull request trên nhánh riêng; PR mô tả tính năng nào trong spec được đáp ứng.
- Plan MUST có mục "Constitution Check" đối chiếu sáu nguyên tắc trên.

## Governance

- Constitution này có hiệu lực cao hơn các quy ước khác trong repo.
- Sửa đổi MUST qua PR, ghi rõ lý do, và tăng phiên bản theo semver: MAJOR khi bỏ hoặc định nghĩa
  lại nguyên tắc; MINOR khi thêm nguyên tắc/mục; PATCH khi sửa câu chữ.
- Mỗi plan và review MUST kiểm tra tuân thủ; vi phạm phải được ghi trong mục Complexity Tracking
  kèm lý do.

**Version**: 1.0.0 | **Ratified**: 2026-11-28 | **Last Amended**: 2026-11-28
