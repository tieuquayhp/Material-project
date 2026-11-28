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
