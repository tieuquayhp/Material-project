// Toàn bộ chuỗi giao diện tiếng Việt (constitution I). Không viết chuỗi hiển thị rải rác trong component.
export const vi = {
  app: { name: "Quản lý văn phòng dự án", project: "Dự án Nhà máy Nhiệt điện Long Phú 1" },
  formType: { steel: "Thép", other: "Vật tư khác" },
  status: {
    draft: "Nháp",
    in_review: "Đang duyệt",
    returned: "Bị trả lại",
    approved: "Đã duyệt",
    ordered: "Đã đặt hàng",
    delivered: "Đã giao đủ",
    cancelled: "Đã huỷ",
  },
  attachmentSlot: {
    pdn: "Phiếu đề nghị",
    delivery_note: "Phiếu giao hàng",
    supplier_payment_request: "Đề nghị TT NCC",
    payment_file: "Hồ sơ TT",
    debit_file: "Hồ sơ báo nợ",
  },
  poStatus: { open: "Chưa nhận đủ", received: "Đã nhận đủ", cancelled: "Đã huỷ" },
  errors: {
    VALIDATION: "Dữ liệu chưa hợp lệ",
    DUPLICATE_NO: "Số phiếu đã tồn tại trong công ty này",
    NOT_EDITABLE: "Phiếu không còn ở trạng thái Nháp nên không sửa được",
    HAS_ACTIVE_PO: "Phiếu đã có đơn đặt hàng, cần huỷ đơn trước",
    NO_WORKFLOW: "Chưa có quy trình duyệt cho công ty và loại phiếu này, hãy báo quản trị",
    NOT_ASSIGNEE: "Bạn không phải người duyệt của bước hiện tại",
    QTY_EXCEEDS_REQUESTED: "Số lượng duyệt không được lớn hơn số lượng yêu cầu",
    FILE_TOO_LARGE: "File vượt quá giới hạn dung lượng cho phép",
    TEMPLATE_NOT_FOUND: "Không tìm thấy file mẫu Excel",
    TEMPLATE_SHEET_NOT_FOUND: "File mẫu không có sheet đã khai báo trong cấu hình",
    TEMPLATE_INVALID: "File mẫu Excel bị hỏng hoặc không đúng định dạng .xlsx",
    NOT_ALLOWED: "Bạn không có quyền thực hiện thao tác này",
    DUPLICATE_EMAIL: "Email này đã có tài khoản",
    DUPLICATE_NAME: "Tên hoặc mã này đã tồn tại",
    PO_OVER_ORDERED: "Tổng số đặt vượt số duyệt của phiếu, cần xác nhận đặt vượt",
    PO_REQUEST_NOT_APPROVED: "Chỉ đặt hàng được cho phiếu đã duyệt",
    PO_DUPLICATE_NO: "Số đơn đặt hàng đã tồn tại",
    PO_CANCELLED: "Đơn đã huỷ nên không sửa được",
    PO_HAS_RECEIPTS: "Đơn đã nhận hàng nên không xoá được, hãy huỷ đơn",
    IN_USE:
      "Đang được dùng trong phiếu hoặc đơn đặt hàng nên không xoá được, hãy bỏ chọn Đang dùng",
    UNKNOWN: "Có lỗi xảy ra, vui lòng thử lại",
  },
  warnings: {
    EXPECTED_BEFORE_REQUEST: "Ngày dự kiến sớm hơn ngày đề nghị",
  },
} as const;

export type ErrorCode = keyof typeof vi.errors;
