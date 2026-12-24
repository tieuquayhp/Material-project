# Material-project

Web app quản lý **phiếu đề nghị cấp vật tư** — Dự án Nhà máy Nhiệt điện Long Phú 1 (BDCC).

Tài liệu đặc tả theo Spec Kit: [`specs/001-quan-ly-phieu-de-nghi/`](specs/001-quan-ly-phieu-de-nghi/)
(spec, plan, data model, tasks). Nguyên tắc dự án: [`.specify/memory/constitution.md`](.specify/memory/constitution.md).

## Công nghệ

Next.js 15 (App Router, TypeScript) · Postgres 16 (RLS) · PostgREST v12 · tự host trên NAS Synology
bằng Docker, ra Internet qua Cloudflare Tunnel (spec 003, từ 29/11/2026; trước đó dùng Supabase).

- Đăng nhập do app tự làm: phiên JWT trong cookie httpOnly `mp_session`; trình duyệt gọi dữ liệu qua
  `/api/rest/*` (app gắn token rồi chuyển tới PostgREST), quyền vẫn do RLS trong Postgres quyết định.
- File đính kèm, file scan hợp đồng, file tracking lưu trong thư mục `FILES_DIR` (trên NAS:
  `material-project-data/files`); siêu dữ liệu ở bảng `storage.objects`, quyền đọc/ghi theo RLS.

## Chạy thử trên máy

Cần Postgres + PostgREST. Cách nhanh nhất là dùng DB và PostgREST của bộ compose E2E (DB tạm trong RAM,
dữ liệu mẫu ẩn danh, tài khoản `admin@e2e.test` / `E2e-Mk-2026`), mở cổng PostgREST ra máy bằng một
file override (không commit):

```bash
cat > compose.local.yml <<'YML'
services:
  rest:
    ports: ["3001:3000"]
YML
docker compose -f deploy/nas/e2e/docker-compose.yml -f compose.local.yml up -d db rest
cp .env.example .env.local     # POSTGREST_URL=http://localhost:3001, JWT_SECRET lấy đúng giá trị thử trong compose E2E
pnpm install && pnpm dev       # http://localhost:3000
```

## Kiểm thử

```bash
pnpm test        # unit: số phiếu, quy đổi thép, xuất Excel theo mẫu, phiên, file
pnpm test:db     # migrations + RLS + quy trình duyệt trên Postgres local
pnpm typecheck
```

E2E (Playwright, desktop 1280 và mobile 360) chạy trên NAS bằng task DSM "Kiem thu E2E Material"
(`deploy/nas/e2e/run-e2e.sh`), stack riêng `material-e2e`, không đụng dữ liệu thật.

## Mẫu Excel

`templates/excel/` chứa 2 mẫu phiếu (Thép, Khác) và file bản đồ ô `*.map.json`. Code xuất file chỉ ghi
vào các ô khai báo trong bản đồ, giữ nguyên định dạng, công thức, ô gộp, vùng in và hình vẽ của mẫu,
và luôn tạo file mới.

## Hợp đồng, lũy kế cấp hàng và thông báo (spec 002)

Đặc tả: [`specs/002-hop-dong-luy-ke-cap-hang/`](specs/002-hop-dong-luy-ke-cap-hang/).

- **Quản trị › Nạp tracking** (quyền `tracking.import`): tải lên file nén thư mục `Du lieu luy ke`
  (hoặc từng file). App tự chọn bản `_vNN` mới nhất, hiển thị xem trước (Thêm mới / Thay đổi /
  Không đổi / Không còn trong file), cho ghép mã NCC và tên vật tư với danh mục rồi mới áp dụng.
  Bảng ghép được nhớ cho các lần nạp sau. Số liệu tiền nạp nguyên như tracking, chỉ đọc trong app;
  muốn sửa thì sửa tracking rồi nạp lại. Nạp lại cùng file không tạo thay đổi.
- **Hợp đồng** (`/hop-dong`, quyền `contracts.view` / `contracts.write`): hợp đồng nguyên tắc,
  hợp đồng mua bán, phụ lục; danh sách vật tư kèm khối lượng hợp đồng (để trống = không giới hạn);
  trạng thái tự tính Chưa hiệu lực / Còn hiệu lực / Sắp hết hạn / Hết hạn / Đã hủy. Số ngày "sắp hết
  hạn" lấy từ `app_settings.contract_expiring_days` (mặc định 30). Đơn đặt hàng gắn được với hợp
  đồng còn hiệu lực của cùng NCC.
- **Khối lượng** (`/khoi-luong`, quyền `volume.view`): lũy kế theo NCC × công ty nhận × vật tư so với
  khối lượng hợp đồng, lọc theo NCC/công ty/vật tư/hợp đồng/thời gian, xem chi tiết từng lần cấp,
  xuất Excel. Số liệu tôn trọng phạm vi công ty người dùng được xem.
- **Thông báo** (chuông trên thanh đầu trang, trang `/thong-bao`): vượt khối lượng hợp đồng, cấp
  ngoài hợp đồng (sinh sau mỗi lần nạp tracking), hợp đồng sắp hết hạn, nạp tracking xong, phiếu chờ
  duyệt / bị trả lại. Người nhận xác định theo quyền và phạm vi công ty; mỗi người tự bật/tắt từng
  loại. Không gửi email hay tin nhắn ngoài app.

## Vận hành trên NAS (spec 003)

Đặc tả: [`specs/003-tu-host-postgres/`](specs/003-tu-host-postgres/).

### Thư mục trên NAS

| Đường dẫn | Nội dung |
|---|---|
| `/volume1/docker/material-project` | Mã nguồn (nhánh `main`), `docker-compose.yml` gốc repo. `.env` là liên kết tới `.env` bên dưới |
| `/volume1/docker/material-project-data/.env` | Bí mật: mật khẩu Postgres, `JWT_SECRET`, `TUNNEL_TOKEN` (sinh bởi `deploy/nas/init-secrets.sh`, không commit, không gửi qua chat) |
| `…/material-project-data/pg` | Dữ liệu Postgres |
| `…/material-project-data/files` | File đính kèm, file scan hợp đồng, file tracking |
| `…/material-project-data/backup` | Bản sao lưu DB (`material-*.dump`), `backup.log`, `TRANG-THAI.txt` |
| `…/material-project-data/bao-tri` | Nhật ký các thao tác bảo trì, `KET-QUA.txt` |
| `…/material-project-data/LIVE` | Đánh dấu DB NAS đang chạy thật (script chuyển dữ liệu từ Supabase sẽ từ chối chép đè) |

Container (project `material-project`): `material-db`, `material-rest`, `material-project` (app, cổng
3000), `material-cloudflared`.

### Các task trong DSM › Control Panel › Task Scheduler (đều chạy bằng root)

| Task | Khi nào | Việc làm |
|---|---|---|
| Cap nhat Material-project tu GitHub | Chạy tay sau khi merge vào `main` | Tải `main` → `docker compose build material` → `docker compose up -d`. Build lỗi thì app cũ vẫn chạy. Nhật ký: `/volume1/docker/material-update.log` |
| Sao luu DB Material | 02:00 hằng đêm | `deploy/nas/backup/backup.sh`: `pg_dump -Fc` toàn bộ DB, đọc lại kiểm tra, giữ 14 bản mới nhất |
| Bao tri Material | Chạy tay | `deploy/nas/bao-tri/run.sh`: chỉ chạy thao tác ghi trong file `material-project-data/BAO-TRI` (xem dưới) |
| Kiem thu E2E Material | Chạy tay | Bộ E2E trên stack riêng |
| Chuyen du lieu Supabase sang NAS | Không dùng nữa | Script chuyển dữ liệu (`deploy/nas/migrate/`); có chế độ `ROLLBACK` về bản Supabase (xem dưới) |

### Sao lưu

- DB: tự động mỗi đêm (task trên). Kiểm tra nhanh: mở `backup/TRANG-THAI.txt` — dòng đầu phải là `OK <ngày>`.
- File đính kèm và bản sao lưu DB vẫn nằm cùng NAS: nên thêm thư mục `docker/material-project-data`
  (trừ `pg/`) vào Hyper Backup để có bản ở nơi khác.

### Bảo trì (task "Bao tri Material")

Tạo file văn bản `BAO-TRI` (không đuôi) trong `docker/material-project-data` bằng File Station, rồi chạy
task. Dòng 1 là tên thao tác, dòng 2 là tham số nếu cần. Chạy xong file tự xoá; kết quả ở `bao-tri/KET-QUA.txt`.

| Thao tác | Dòng 2 | Việc làm |
|---|---|---|
| `khoi-phuc` | tên file, vd `material-20261129-212536.dump` | Sao lưu DB hiện tại → dừng app → giữ DB hiện tại với tên `material_truoc_kp_<thời gian>` → tạo DB mới từ bản sao lưu → bật app. Lỗi thì tự trả lại DB hiện tại |
| `ap-dung-migration` | tên file trong `supabase/migrations/`, vd `20261130000027_rls_perf.sql` | Sao lưu DB → chạy file trong một transaction (lỗi thì không đổi gì) → PostgREST nạp lại schema. Ghi vào `bao-tri/da-ap-dung.txt`; không chạy lại file đã áp. Site không dừng |
| `nhap-phieu` | — | Cần thư mục `material-project-data/nhap-phieu` (gồm `import.sql` và `pdf/`, tải lên bằng File Station). Sao lưu DB → chạy `import.sql` → chép PDF vào kho file theo bảng `attachments` → đổi tên thư mục thành `nhap-phieu-da-nhap-<thời gian>`. Dữ liệu phiếu là thông tin nội bộ nên không để trong repo |
| `doi-collation` | — | Đổi DB sang sắp xếp chữ ICU en-US (đã chạy 29/11/2026; chạy lại sẽ tự bỏ qua) |

Thêm thao tác mới: viết script trong `deploy/nas/bao-tri/`, thêm vào danh sách trong `run.sh`, merge vào
`main`, chạy task cập nhật rồi mới dùng. Các DB `material_cu_*` / `material_truoc_kp_*` được giữ lại để
dự phòng; xoá khi chắc chắn không cần.

### Người dùng và mật khẩu

Quản trị › Người dùng: tạo tài khoản, khoá/mở, đặt lại mật khẩu (quyền quản trị người dùng). Mật khẩu
lưu dạng bcrypt trong `auth.users`; đăng nhập sai nhiều lần bị tạm khoá (`auth.login_failures`).

### Quay lại Supabase (chỉ khi project Supabase còn chạy)

1. Tạo file `ROLLBACK` trong `material-project-data`, chạy task "Chuyen du lieu Supabase sang NAS":
   bật lại image `material-project:truoc-003` và compose cũ (sao lưu ở `material-project-data/sao-luu-truoc-003`).
2. Revert PR #18 trên GitHub trước khi chạy lại task cập nhật.
3. Dữ liệu nhập trên NAS sau 29/11/2026 không tự sang Supabase.

### Thay đổi cấu trúc DB về sau

Schema khởi tạo nằm ở `deploy/nas/initdb/10-schema.sql` (sinh bởi `deploy/nas/build-schema.sh` từ
`supabase/migrations/`), chỉ chạy khi DB còn trống. Migration mới cho DB đang chạy: merge vào `main`,
chạy task cập nhật, rồi áp từng file theo thứ tự tên bằng thao tác bảo trì `ap-dung-migration`. Nhớ chạy lại
`deploy/nas/build-schema.sh` để `10-schema.sql` có cả migration mới (cho lần cài mới). Các file
`supabase/deploy/update-*.sql` là lịch sử thời Supabase.
