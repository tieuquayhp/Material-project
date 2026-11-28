import Link from "next/link";
import { notFound } from "next/navigation";
import { supabaseServer } from "@/lib/supabase/server";
import { loadRoles } from "@/lib/roles";
import { deleteRole } from "@/lib/actions/roles";
import { ConfirmDelete } from "@/components/confirm-delete";
import { Alert, Card, LinkButton, RowList, SectionTitle, rowLinkCls } from "@/components/ui";
import { Icon } from "@/components/icons";
import { AdminShell } from "../../admin-guard";
import { RoleForm } from "../role-form";

export const metadata = { title: "Vai trò" };

export default async function RolePage({ params }: { params: Promise<{ code: string }> }) {
  const { code } = await params;
  const sb = await supabaseServer();
  const [{ roles, permissions, ready }, { data: members }] = await Promise.all([
    loadRoles(),
    sb.from("profiles").select("id, full_name, position, is_active").contains("roles", [code]).order("full_name"),
  ]);
  const role = roles.find((r) => r.code === code);
  if (!ready || !role) notFound();
  const list = members ?? [];

  return (
    <AdminShell
      title={role.name}
      perm="admin.roles"
      back={{ href: "/quan-tri/phan-quyen", label: "Phân quyền" }}
      actions={
        role.code !== "admin" && (
          <LinkButton href={`/quan-tri/phan-quyen/moi?tu=${role.code}`} icon="copy">
            Sao chép
          </LinkButton>
        )
      }
    >
      <p className="text-sm text-[var(--muted)]">
        Mã <code>{role.code}</code>
        {role.is_system && " · vai trò mặc định của hệ thống (sửa quyền được, không xoá được)"}
      </p>
      <div className="grid grid-cols-1 gap-4 lg:grid-cols-[3fr_1fr]">
        <Card>
          {role.code === "admin" ? (
            <Alert tone="warn">
              Vai trò Quản trị luôn có toàn bộ quyền, gồm cả phần chỉ quản trị mới làm được (Nhập file cũ, gán vai
              trò Quản trị). Không sửa quyền được.
            </Alert>
          ) : (
            <RoleForm role={role} permissions={permissions} />
          )}
        </Card>
        <div className="flex flex-col gap-3">
          <SectionTitle aside={`${list.length} người`}>Người có vai trò này</SectionTitle>
          {list.length === 0 ? (
            <p className="text-sm text-[var(--muted)]">Chưa gán cho ai.</p>
          ) : (
            <RowList>
              {list.map((u) => (
                <li key={u.id}>
                  <Link href={`/quan-tri/nguoi-dung/${u.id}`} className={rowLinkCls}>
                    <span className="min-w-0">
                      <span className={u.is_active ? "block truncate" : "block truncate line-through opacity-60"}>
                        {u.full_name || "(chưa có tên)"}
                      </span>
                      {u.position && <span className="block truncate text-xs text-[var(--muted)]">{u.position}</span>}
                    </span>
                    <Icon name="right" className="size-4 shrink-0 text-[var(--muted)]" />
                  </Link>
                </li>
              ))}
            </RowList>
          )}
          {!role.is_system && list.length === 0 && (
            <ConfirmDelete
              action={deleteRole.bind(null, role.code)}
              label="Xoá vai trò"
              confirm={`Xoá vai trò “${role.name}”?`}
              redirectTo="/quan-tri/phan-quyen"
            />
          )}
        </div>
      </div>
    </AdminShell>
  );
}
