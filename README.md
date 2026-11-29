# Material-project

Web app quản lý **phiếu đề nghị cấp vật tư** — Dự án Nhà máy Nhiệt điện Long Phú 1 (BDCC).

Tài liệu đặc tả theo Spec Kit: [`specs/001-quan-ly-phieu-de-nghi/`](specs/001-quan-ly-phieu-de-nghi/)
(spec, plan, data model, tasks). Nguyên tắc dự án: [`.specify/memory/constitution.md`](.specify/memory/constitution.md).

## Công nghệ

Next.js 15 (App Router, TypeScript) · Supabase (Postgres + RLS, Auth, Storage) · Vercel.

## Chạy thử

```bash
pnpm install
cp .env.example .env.local     # điền URL và anon key của Supabase
pnpm dev                       # http://localhost:3000
```

## Kiểm thử

```bash
pnpm test        # unit: số phiếu, quy đổi thép, xuất Excel theo mẫu
pnpm test:db     # migrations + RLS + quy trình duyệt trên Postgres local
pnpm typecheck
```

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

## Cập nhật cơ sở dữ liệu đang chạy

Với Supabase đã cài từ trước, chạy lần lượt các file trong `supabase/deploy/` bằng SQL Editor theo
đúng thứ tự số (bỏ qua các đợt đã chạy). Mỗi file chạy lại nhiều lần vẫn an toàn; riêng khi chạy lại `update-15` thì phải chạy lại cả
`update-16` đến `update-18` vì các đợt sau gắn thêm bước vào hàm nạp tracking. Spec 002 gồm:

1. `update-15-nap-tracking.sql` — quyền mới, cài đặt chung, bảng và hàm nạp tracking.
2. `update-16-hop-dong.sql` — hợp đồng NCC, vật tư hợp đồng, file scan, gắn đơn đặt hàng.
3. `update-17-khoi-luong.sql` — view và hàm dashboard khối lượng.
4. `update-18-thong-bao.sql` — thông báo trong app, cài đặt bật/tắt, gắn vào bước áp dụng nạp tracking.

Cài mới từ đầu: chạy `setup-all.sql` rồi các file `update-*` theo thứ tự, sau đó `make-admin.sql`.
