import { loadRoles } from "@/lib/roles";
import { Alert, Card } from "@/components/ui";
import { AdminShell } from "../../admin-guard";
import { RoleForm } from "../role-form";

export const metadata = { title: "Thêm vai trò" };

export default async function NewRolePage({ searchParams }: { searchParams: Promise<{ tu?: string }> }) {
  const { tu } = await searchParams;
  const { roles, permissions, ready } = await loadRoles();
  // ?tu=<mã>: sao chép quyền từ một vai trò có sẵn
  const src = roles.find((r) => r.code === tu && r.code !== "admin");
  return (
    <AdminShell title="Thêm vai trò" perm="admin.roles" back={{ href: "/quan-tri/phan-quyen", label: "Phân quyền" }}>
      {!ready ? (
        <Alert>Chưa chạy file cập nhật SQL đợt 12 (Phân quyền) trên Supabase.</Alert>
      ) : (
        <Card>
          {src && <p className="mb-3 text-sm text-[var(--muted)]">Sao chép quyền từ vai trò “{src.name}”.</p>}
          <RoleForm
            isNew
            permissions={permissions}
            role={{ code: "", name: src ? `${src.name} (bản sao)` : "", description: "", permissions: src?.permissions ?? [] }}
          />
        </Card>
      )}
    </AdminShell>
  );
}
