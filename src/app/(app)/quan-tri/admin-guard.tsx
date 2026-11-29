import type { ReactNode } from "react";
import { can, getMe, isAdmin, type Me, type Perm } from "@/lib/data";
import { Alert, PageHeader } from "@/components/ui";
import { SubTabs } from "@/components/nav-links";

/** perm "admin": chỉ vai trò Quản trị; còn lại là quyền cấp trong Phân quyền */
export type AdminPerm = Perm | "admin";

const tabs: { href: string; label: string; perm: AdminPerm }[] = [
  { href: "/quan-tri/nguoi-dung", label: "Người dùng", perm: "admin.users" },
  { href: "/quan-tri/phan-quyen", label: "Phân quyền", perm: "admin.roles" },
  { href: "/quan-tri/quy-trinh", label: "Quy trình duyệt", perm: "admin.workflows" },
  { href: "/quan-tri/danh-muc", label: "Danh mục chung", perm: "admin.catalog" },
  { href: "/quan-tri/nap-tracking", label: "Nạp tracking", perm: "tracking.import" },
  { href: "/quan-tri/luy-ke", label: "Lũy kế vật tư", perm: "admin.catalog" },
  { href: "/quan-tri/nhap-file-cu", label: "Nhập file cũ", perm: "admin" },
];

const allowed = (me: Me | null, p: AdminPerm) => (p === "admin" ? isAdmin(me) : can(me, p));

/** Tab quản trị đầu tiên người dùng được vào (null nếu không có) */
export function firstAdminTab(me: Me | null) {
  return tabs.find((t) => allowed(me, t.perm))?.href ?? null;
}

export async function AdminShell({
  title,
  perm = "admin",
  back,
  actions,
  children,
}: {
  title: string;
  perm?: AdminPerm;
  back?: { href: string; label: string };
  actions?: ReactNode;
  children: ReactNode;
}) {
  const me = await getMe();
  const mine = tabs.filter((t) => allowed(me, t.perm));
  if (!allowed(me, perm))
    return <Alert>Bạn chưa được cấp quyền vào mục này. Hãy liên hệ quản trị để được phân quyền.</Alert>;
  return (
    <section className="flex flex-col gap-4">
      {mine.length > 1 && <SubTabs items={mine} />}
      <PageHeader title={title} back={back}>
        {actions}
      </PageHeader>
      {children}
    </section>
  );
}
