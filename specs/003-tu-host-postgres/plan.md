# Plan 003 — Postgres + PostgREST trên NAS

## Kiến trúc
```
Trình duyệt ──HTTPS──> Cloudflare Tunnel ──> material (Next.js)
                                              ├─ /api/auth/*     đăng nhập/đăng xuất (JWT cookie)
                                              ├─ /api/rest/*     proxy → rest:3000 (PostgREST) + Authorization
                                              ├─ /api/storage/*  ghi/đọc file trong /data/files
                                              └─ server code  ── PostgREST (cùng client)
rest (PostgREST) ──> db (Postgres 16)  [mạng Docker nội bộ]
```
- Client trong code giữ giao diện `from()/rpc()/storage/auth.getUser()` (dùng `@supabase/postgrest-js`),
  nên ~150 truy vấn và 37 lời gọi hàm không phải sửa.
- `auth.users`, `auth.uid()` giữ tên cũ (schema `auth` giờ do app quản lý), nên RLS và hàm SQL không đổi.
- Đăng nhập: hàm `app_login` (security definer) so mật khẩu bằng `crypt()`; app ký JWT HS256 (`jose`).
- File: hàm `storage_object_put` / `storage_object_readable` chạy với quyền người dùng để áp RLS
  `storage.objects` hiện có; nội dung file lưu ở `/data/files/<bucket>/<path>`.
- Khởi tạo DB: `deploy/nas/build-schema.sh` gộp bootstrap + migrations + seed + update-06…19 thành
  `deploy/nas/initdb/01-schema.sql` (Postgres tự chạy lần đầu).

## Constitution Check
- I. Tiếng Việt: thông báo đăng nhập, lỗi file bằng tiếng Việt. ✅
- II. Toàn vẹn dữ liệu: đối soát số dòng/số file khi chuyển; không xoá dữ liệu Supabase cho tới khi xác nhận. ✅
- III. Mẫu Excel: không đụng. ✅
- IV. Cấu hình tách logic: URL, khoá, thư mục file, giới hạn dung lượng qua biến môi trường. ✅
- V. Kiểm thử: test SQL cho đăng nhập/lưu file; unit test phiên/đường dẫn; E2E trên NAS. ✅
- VI. Điện thoại: giao diện không đổi; E2E kiểm 360px. ✅

## Rủi ro
- RAM NAS 4 GB: Postgres (~150–250 MB) + PostgREST (~20 MB) — thấp hơn Supabase rút gọn.
- Mất Supabase Studio: quản trị DB qua psql trong container hoặc Adminer khi cần.
