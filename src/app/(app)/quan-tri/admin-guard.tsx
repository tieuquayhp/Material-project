import type { ReactNode } from "react";
import { getMe } from "@/lib/data";
import { Alert, PageHeader } from "@/components/ui";
import { SubTabs } from "@/components/nav-links";

const tabs = [
  { href: "/quan-tri/nguoi-dung", label: "Người dùng" },
  { href: "/quan-tri/quy-trinh", label: "Quy trình duyệt" },
  { href: "/quan-tri/danh-muc", label: "Công ty, đơn vị, hạng mục" },
  { href: "/quan-tri/vat-tu", label: "Vật tư" },
  { href: "/quan-tri/nhap-file-cu", label: "Nhập file cũ" },
];

export async function AdminShell({ title, children }: { title: string; children: ReactNode }) {
  const me = await getMe();
  if (!me?.roles.includes("admin")) return <Alert>Chỉ quản trị mới vào được mục này.</Alert>;
  return (
    <section className="flex flex-col gap-4">
      <SubTabs items={tabs} />
      <PageHeader title={title} />
      {children}
    </section>
  );
}
