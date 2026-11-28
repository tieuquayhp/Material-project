import Link from "next/link";
import { vi } from "@/lib/i18n/vi";

const nav = [
  { href: "/phieu", label: "Phiếu đề nghị" },
  { href: "/cho-duyet", label: "Chờ tôi duyệt" },
  { href: "/tong-quan", label: "Tổng quan" },
];

export default function AppLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className="mx-auto flex max-w-5xl flex-col gap-4 px-4 py-4">
      <header className="flex flex-col gap-2">
        <p className="text-lg font-bold">{vi.app.name}</p>
        <nav className="sticky top-0 flex gap-1 overflow-x-auto rounded-full border border-[var(--line)] bg-[var(--surface)] p-1">
          {nav.map((n) => (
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
