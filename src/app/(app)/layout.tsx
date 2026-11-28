import Link from "next/link";
import { vi } from "@/lib/i18n/vi";
import { getMe } from "@/lib/data";
import { signOut } from "@/lib/actions/requests";

const nav = [
  { href: "/phieu", label: "Phiếu đề nghị" },
  { href: "/cho-duyet", label: "Chờ tôi duyệt" },
  { href: "/tong-quan", label: "Tổng quan" },
];

export default async function AppLayout({ children }: { children: React.ReactNode }) {
  const me = await getMe();
  return (
    <div className="mx-auto flex max-w-5xl flex-col gap-4 px-4 py-4">
      <header className="flex flex-col gap-2">
        <div className="flex items-center justify-between gap-2">
          <p className="text-lg font-bold">{vi.app.name}</p>
          {me && (
            <form action={signOut} className="flex min-w-0 items-center gap-2 text-xs text-[var(--muted)]">
              <span className="truncate">{me.fullName || me.email}{me.unitName ? ` · ${me.unitName}` : ""}</span>
              <button className="shrink-0 rounded-lg border border-[var(--line)] px-3 py-1 font-semibold">Đăng xuất</button>
            </form>
          )}
        </div>
        <nav className="sticky top-0 flex gap-1 overflow-x-auto rounded-full border border-[var(--line)] bg-[var(--surface)] p-1">
          {[...nav, ...(me?.roles.includes("admin") ? [{ href: "/quan-tri", label: "Quản trị" }] : [])].map((n) => (
            <Link key={n.href} href={n.href} className="whitespace-nowrap rounded-full px-4 py-2 text-sm font-semibold text-[var(--muted)] hover:text-[var(--fg)]">
              {n.label}
            </Link>
          ))}
        </nav>
      </header>
      {children}
    </div>
  );
}
