# Tasks 003

- [x] T001 Bootstrap Postgres thường: roles, schema `auth`, `storage`, `extensions` (`supabase/bootstrap.sql`)
- [x] T002 Migration `20261129000025_self_host.sql`: `auth.uid()` đọc cả `request.jwt.claims`; `app_login`; hàm lưu file; quyền `authenticator`
- [x] T003 `supabase/tests/run.sh` dùng bootstrap mới; test SQL đăng nhập + lưu file
- [x] T004 `deploy/nas/build-schema.sh` sinh `initdb/10-schema.sql`
- [x] T005 Client PostgREST thay `@supabase/ssr` (server + trình duyệt), `auth.getUser`, `storage`
- [x] T006 Phiên JWT (`jose`), middleware, `/api/auth/login|logout|me`, trang đăng nhập
- [x] T007 Proxy `/api/rest/[...path]`
- [x] T008 `/api/storage/upload|sign|object`
- [x] T009 Unit test phiên, đường dẫn file, proxy header
- [~] T010 `deploy/nas/docker-compose.yml`, `deploy/nas/init-secrets.sh` (còn: cập nhật task DSM khi chuyển hẳn)
- [x] T011 Playwright: `tests/e2e/*.spec.ts`, dữ liệu mẫu ẩn danh, container chạy trên NAS
- [ ] T012 Chuyển dữ liệu thật + đối soát (hỏi lại trước khi chuyển app)
- [x] T013 README, PR (PR #18 đã merge 29/11/2026; README vận hành NAS)
