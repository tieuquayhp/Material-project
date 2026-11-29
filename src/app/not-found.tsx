import Link from "next/link";

export const metadata = { title: "Không tìm thấy trang" };

/** Trang 404 tiếng Việt (thay trang mặc định tiếng Anh của Next.js) */
export default function NotFound() {
  return (
    <main className="mx-auto flex min-h-[60vh] max-w-md flex-col items-center justify-center gap-4 px-4 text-center">
      <p className="num text-5xl font-bold text-[var(--muted)]">404</p>
      <h1 className="text-lg font-semibold">Không tìm thấy trang</h1>
      <p className="text-sm text-[var(--muted)]">
        Đường dẫn không đúng, hoặc chứng từ đã bị xoá / bạn không có quyền xem.
      </p>
      <Link
        href="/tong-quan"
        className="inline-flex min-h-10 items-center rounded-lg bg-[var(--accent)] px-4 text-sm font-semibold text-[var(--on-accent)]"
      >
        Về trang Tổng quan
      </Link>
    </main>
  );
}
