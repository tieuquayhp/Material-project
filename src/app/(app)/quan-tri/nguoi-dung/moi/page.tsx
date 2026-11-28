import { supabaseServer } from "@/lib/supabase/server";
import { getMe, isAdmin } from "@/lib/data";
import { loadRoles } from "@/lib/roles";
import { createUser } from "@/lib/actions/users";
import { AdminForm } from "@/components/admin-form";
import { PasswordInput } from "@/components/user-form-parts";
import { Card, Field, inputCls } from "@/components/ui";
import { AdminShell } from "../../admin-guard";
import { RoleChecks, UnitSelect, type UnitOpt } from "../shared";

export const metadata = { title: "Thêm người dùng" };

export default async function NewUserPage() {
  const sb = await supabaseServer();
  const [me, { data: units }, { roles }] = await Promise.all([
    getMe(),
    sb.from("units").select("id, name, company_id").order("name"),
    loadRoles(),
  ]);
  return (
    <AdminShell
      title="Thêm người dùng"
      perm="admin.users"
      back={{ href: "/quan-tri/nguoi-dung", label: "Người dùng" }}
    >
      <Card>
        <AdminForm action={createUser} submitLabel="Tạo tài khoản" className="flex flex-col gap-3">
          <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
            <Field label="Email đăng nhập">
              <input name="email" type="email" required className={inputCls} autoComplete="off" />
            </Field>
            <Field label="Mật khẩu ban đầu" hint="Ít nhất 8 ký tự, báo riêng cho người dùng">
              <PasswordInput required />
            </Field>
            <Field label="Họ tên">
              <input name="full_name" required className={inputCls} />
            </Field>
            <Field label="Chức vụ">
              <input name="position" className={inputCls} />
            </Field>
            <Field label="Đơn vị" hint="Quyết định công ty mà người dùng làm việc">
              <UnitSelect units={(units ?? []) as UnitOpt[]} />
            </Field>
          </div>
          <RoleChecks roles={roles} value={["requester"]} canGrantAdmin={isAdmin(me)} />
        </AdminForm>
      </Card>
    </AdminShell>
  );
}
