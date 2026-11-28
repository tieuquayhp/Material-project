import Link from "next/link";
import type { ReactNode } from "react";
import { getMe } from "@/lib/data";
import { Alert } from "@/components/ui";

const tabs = [
  { href: "/quan-tri/nguoi-dung", label: "Người dùng" },
  { href: "/quan-tri/quy-trinh", label: "Quy trình duyệt" },
  { href: "/quan-tri/danh-muc", label: "Công ty, đơn vị, hạng mục" },
  { href: "/quan-tri/vat-tu", label: "Vật tư" },
];

export async function AdminShell({ title, children }: { title: string; children: ReactNode }) {
  const me = await getMe();
  if (!me?.roles.includes("admin")) return <Alert>Chỉ quản trị mới vào được mục này.</Alert>;
  return (
    <section className="flex flex-col gap-3">
      <div className="flex flex-wrap gap-2 text-sm">
        {tabs.map((t) => (
          <Link key={t.href} href={t.href} className="rounded-lg border border-[var(--line)] bg-[var(--surface)] px-3 py-1 font-semibold">{t.label}</Link>
        ))}
      </div>
      <h1 className="text-xl font-bold">{title}</h1>
      {children}
    </section>
  );
}
