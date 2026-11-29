# Tasks 003

- [ ] T001 Bootstrap Postgres thường: roles, schema `auth`, `storage`, `extensions` (`db/bootstrap.sql`)
- [ ] T002 Migration `20261129000025_self_host.sql`: `auth.uid()` đọc cả `request.jwt.claims`; `app_login`; hàm lưu file; quyền `authenticator`
- [ ] T003 `supabase/tests/run.sh` dùng bootstrap mới; test SQL đăng nhập + lưu file
- [ ] T004 `deploy/nas/build-schema.sh` sinh `initdb/01-schema.sql`
- [ ] T005 Client PostgREST thay `@supabase/ssr` (server + trình duyệt), `auth.getUser`, `storage`
- [ ] T006 Phiên JWT (`jose`), middleware, `/api/auth/login|logout|me`, trang đăng nhập
- [ ] T007 Proxy `/api/rest/[...path]`
- [ ] T008 `/api/storage/upload|sign|object`
- [ ] T009 Unit test phiên, đường dẫn file, proxy header
- [ ] T010 `deploy/nas/docker-compose.yml`, `deploy/nas/init-secrets.sh`, cập nhật task DSM
- [ ] T011 Playwright: `tests/e2e/*.spec.ts`, dữ liệu mẫu ẩn danh, container chạy trên NAS
- [ ] T012 Chuyển dữ liệu thật + đối soát (hỏi lại trước khi chuyển app)
- [ ] T013 README, PR
