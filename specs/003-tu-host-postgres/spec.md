# Spec 003 — Tự host cơ sở dữ liệu trên NAS (bỏ Supabase)

**Trạng thái**: Đang làm · **Ngày**: 29/11/2026 · **Người yêu cầu**: Quang (BDCC)

## Bối cảnh
App đang dùng Supabase Cloud (Postgres, Auth, REST, Storage). App chạy trên NAS Synology DS923+ của công ty
qua Cloudflare Tunnel. Người dùng muốn đưa toàn bộ dữ liệu về NAS và không phụ thuộc Supabase. App chưa đưa
vào dùng chính thức nên chấp nhận thay đổi lớn. Phương án đã chọn: **Postgres + PostgREST** chạy nội bộ trên
NAS; đăng nhập và lưu file làm trong app.

## User stories
- **US1 – Đăng nhập không cần Supabase (P1)**: người dùng đăng nhập bằng email + mật khẩu hiện có; phiên lưu
  trong cookie an toàn; đăng xuất được; chưa đăng nhập bị chuyển về trang đăng nhập.
  - Chấp nhận: mật khẩu cũ (bcrypt) dùng được ngay sau khi chuyển; sai mật khẩu báo lỗi tiếng Việt; tài khoản
    bị khoá không đăng nhập được.
- **US2 – Dữ liệu và phân quyền giữ nguyên (P1)**: mọi trang, phân quyền theo vai trò và phạm vi công ty hoạt
  động như trước; RLS và các hàm SQL giữ nguyên.
- **US3 – File lưu trên NAS (P1)**: đính kèm phiếu, file scan hợp đồng, file tracking lưu trong thư mục trên
  NAS; quyền xem/tải như trước; xem trực tiếp PDF/ảnh; giới hạn dung lượng cấu hình được.
- **US4 – Chuyển dữ liệu thật (P1)**: toàn bộ bảng, tài khoản và file từ Supabase sang NAS; đối soát số dòng và
  số file trước/sau (Constitution II).
- **US5 – Kiểm thử E2E (P2)**: Playwright chạy trên NAS với dữ liệu mẫu ẩn danh, ở 360px và 1280px.

## Yêu cầu
- **FR-001**: Postgres và PostgREST chỉ truy cập nội bộ (mạng Docker), không mở cổng ra ngoài.
- **FR-002**: Trình duyệt chỉ nói chuyện với app; app chuyển tiếp truy vấn tới PostgREST kèm phiên của người dùng.
- **FR-003**: Phiên là JWT ký bằng khoá bí mật sinh trên NAS, cookie `httpOnly`, `secure`, `sameSite=lax`.
- **FR-004**: Khoá bí mật, mật khẩu DB không nằm trong repo; sinh một lần trên NAS.
- **FR-005**: Ghi file MUST kiểm tra quyền bằng chính chính sách RLS trên `storage.objects` hiện có.
- **FR-006**: Đường dẫn file MUST chặn `..`, đường dẫn tuyệt đối; tải file qua liên kết ký có hạn.
- **FR-007**: Sao lưu: thư mục dữ liệu DB và file nằm trên volume NAS để Hyper Backup sao lưu được.

## Tiêu chí thành công
- **SC-001**: Toàn bộ test hiện có (unit, test:db) đạt trên Postgres thường.
- **SC-002**: Sau khi chuyển, số dòng từng bảng và số file khớp 100% với Supabase.
- **SC-003**: E2E luồng chính đạt trên NAS.
