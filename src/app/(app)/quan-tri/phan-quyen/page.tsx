import Link from "next/link";
import { supabaseServer } from "@/lib/supabase/server";
import { groupPermissions, loadRoles } from "@/lib/roles";
import { Alert, Card, LinkButton } from "@/components/ui";
import { Icon } from "@/components/icons";
import { AdminShell } from "../admin-guard";

export const metadata = { title: "Phân quyền" };

export default async function RolesPage() {
  const sb = await supabaseServer();
  const [{ roles, permissions, ready }, { data: profiles }] = await Promise.all([
    loadRoles(),
    sb.from("profiles").select("roles").eq("is_active", true),
  ]);
  const users = new Map<string, number>();
  for (const p of profiles ?? []) for (const r of p.roles as string[]) users.set(r, (users.get(r) ?? 0) + 1);
  const has = (code: string, perm: string) => code === "admin" || !!roles.find((r) => r.code === code)?.permissions.includes(perm);

  return (
    <AdminShell
      title="Phân quyền"
      perm="admin.roles"
      actions={
        ready && (
          <LinkButton href="/quan-tri/phan-quyen/moi" primary icon="plus">
            Thêm vai trò
          </LinkButton>
        )
      }
    >
      {!ready && (
        <Alert>Chưa chạy file cập nhật SQL đợt 12 (Phân quyền) trên Supabase. Chạy xong tải lại trang này.</Alert>
      )}
      <p className="text-sm text-[var(--muted)]">
        Mỗi vai trò là một nhóm quyền theo tính năng. Một người có thể có nhiều vai trò, quyền là tổng các
        vai trò. Phạm vi công ty vẫn theo đơn vị của người dùng, trừ khi vai trò có quyền “mọi công ty”.
        Vai trò Quản trị luôn có toàn quyền. Gán vai trò cho người dùng ở{" "}
        <Link href="/quan-tri/nguoi-dung" className="font-semibold text-[var(--link)]">
          Quản lý người dùng
        </Link>
        .
      </p>

      {ready && (
        <Card flush>
          <div className="overflow-x-auto">
            <table className="w-full min-w-[640px] border-collapse text-sm">
              <thead>
                <tr className="border-b border-[var(--line)] bg-[var(--surface-2)]">
                  <th scope="col" className="sticky left-0 bg-[var(--surface-2)] px-3 py-2 text-left font-semibold">
                    Quyền
                  </th>
                  {roles.map((r) => (
                    <th key={r.code} scope="col" className="px-2 py-2 text-center align-bottom font-semibold">
                      <Link
                        href={`/quan-tri/phan-quyen/${r.code}`}
                        className="inline-flex flex-col items-center gap-0.5 text-[var(--link)] hover:underline"
                      >
                        {r.name}
                        <span className="num text-xs font-normal text-[var(--muted)]">
                          {users.get(r.code) ?? 0} người
                        </span>
                      </Link>
                    </th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {groupPermissions(permissions).map((g) => (
                  <FeatureRows key={g.feature} feature={g.feature} items={g.items} cols={roles.map((r) => r.code)} has={has} />
                ))}
              </tbody>
            </table>
          </div>
        </Card>
      )}
    </AdminShell>
  );
}

function FeatureRows({
  feature,
  items,
  cols,
  has,
}: {
  feature: string;
  items: { code: string; label: string }[];
  cols: string[];
  has: (role: string, perm: string) => boolean;
}) {
  return (
    <>
      <tr className="border-b border-[var(--line)]">
        <th
          colSpan={cols.length + 1}
          scope="colgroup"
          className="bg-[var(--surface)] px-3 pt-3 pb-1 text-left text-xs font-bold tracking-wide text-[var(--muted)] uppercase"
        >
          {feature}
        </th>
      </tr>
      {items.map((p) => (
        <tr key={p.code} className="border-b border-[var(--line)] last:border-0">
          <th scope="row" className="sticky left-0 bg-[var(--surface)] px-3 py-2 text-left font-normal">
            {p.label}
          </th>
          {cols.map((c) => (
            <td key={c} className="px-2 py-2 text-center">
              {has(c, p.code) ? (
                <Icon name="check" className="mx-auto size-4 text-emerald-600 dark:text-emerald-400" />
              ) : (
                <span className="text-[var(--muted)]" aria-label="không">
                  ·
                </span>
              )}
            </td>
          ))}
        </tr>
      ))}
    </>
  );
}
