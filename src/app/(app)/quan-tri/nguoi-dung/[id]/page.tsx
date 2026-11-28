import Link from "next/link";
import { notFound } from "next/navigation";
import { supabaseServer } from "@/lib/supabase/server";
import { getMe, isAdmin } from "@/lib/data";
import { effectivePermissions, groupPermissions, loadRoles } from "@/lib/roles";
import { resetPassword, updateUser } from "@/lib/actions/users";
import { AdminForm, Check } from "@/components/admin-form";
import { PasswordInput } from "@/components/user-form-parts";
import { UserLockButton } from "@/components/user-lock-button";
import { Alert, Card, Field, SectionTitle, inputCls } from "@/components/ui";
import { Icon } from "@/components/icons";
import { AdminShell } from "../../admin-guard";
import { LockedBadge, RoleChecks, UnitSelect, fmtTime, type UnitOpt, type UserRow } from "../shared";

export const metadata = { title: "Người dùng" };

export default async function UserDetailPage({
  params,
  searchParams,
}: {
  params: Promise<{ id: string }>;
  searchParams: Promise<{ moi?: string }>;
}) {
  const [{ id }, { moi }] = await Promise.all([params, searchParams]);
  const sb = await supabaseServer();
  const [me, { data: users }, { data: units }, { roles, permissions, ready }] = await Promise.all([
    getMe(),
    sb.rpc("admin_list_users"),
    sb.from("units").select("id, name, company_id").order("name"),
    loadRoles(),
  ]);
  const u = ((users ?? []) as UserRow[]).find((x) => x.id === id);
  if (!u) notFound();
  const admin = isAdmin(me);
  // tài khoản quản trị chỉ quản trị mới sửa được
  const readOnly = u.roles.includes("admin") && !admin;
  const self = me?.id === u.id;
  const eff = new Set(effectivePermissions(u.roles, roles, permissions));

  return (
    <AdminShell
      title={u.full_name || u.email}
      perm="admin.users"
      back={{ href: "/quan-tri/nguoi-dung", label: "Người dùng" }}
      actions={!readOnly && !self && <UserLockButton id={u.id} active={u.is_active} />}
    >
      {moi && <Alert tone="ok">Đã tạo tài khoản. Nhớ báo email và mật khẩu ban đầu cho người dùng.</Alert>}
      <p className="flex flex-wrap items-center gap-2 text-sm text-[var(--muted)]">
        {!u.is_active && <LockedBadge />}
        <span>{u.email}</span>·<span>Đăng nhập gần nhất: {fmtTime(u.last_sign_in_at)}</span>
        {u.created_at && <span>· Tạo lúc {fmtTime(u.created_at)}</span>}
      </p>
      {readOnly && <Alert tone="warn">Đây là tài khoản quản trị, chỉ quản trị mới sửa được.</Alert>}

      <div className="grid grid-cols-1 gap-4 lg:grid-cols-[3fr_2fr]">
        <div className="flex flex-col gap-4">
          <Card>
            <SectionTitle>Thông tin và vai trò</SectionTitle>
            {readOnly ? (
              <p className="text-sm">{u.position || "Chưa có chức vụ"}</p>
            ) : (
              <AdminForm action={updateUser} className="flex flex-col gap-3">
                <input type="hidden" name="id" value={u.id} />
                <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
                  <Field label="Họ tên">
                    <input name="full_name" defaultValue={u.full_name} required className={inputCls} />
                  </Field>
                  <Field label="Chức vụ">
                    <input name="position" defaultValue={u.position} className={inputCls} />
                  </Field>
                  <Field label="Đơn vị" className="sm:col-span-2">
                    <UnitSelect units={(units ?? []) as UnitOpt[]} value={u.unit_id} />
                  </Field>
                </div>
                <RoleChecks roles={roles} value={u.roles} canGrantAdmin={admin} />
                {self ? (
                  <input type="hidden" name="is_active" value="on" />
                ) : (
                  <Check name="is_active" label="Đang hoạt động (bỏ chọn để khoá)" defaultChecked={u.is_active} />
                )}
              </AdminForm>
            )}
          </Card>

          {!readOnly && (
            <Card>
              <SectionTitle>Đặt lại mật khẩu</SectionTitle>
              <AdminForm action={resetPassword} submitLabel="Đổi mật khẩu" resetOnOk>
                <input type="hidden" name="id" value={u.id} />
                <Field label="Mật khẩu mới" hint="Ít nhất 8 ký tự, báo riêng cho người dùng">
                  <PasswordInput required />
                </Field>
              </AdminForm>
            </Card>
          )}
        </div>

        <Card>
          <SectionTitle
            aside={
              <Link href="/quan-tri/phan-quyen" className="text-sm font-semibold text-[var(--link)]">
                Phân quyền
              </Link>
            }
          >
            Quyền hiện có
          </SectionTitle>
          {!ready ? (
            <p className="text-sm text-[var(--muted)]">Chạy file SQL đợt 12 để xem chi tiết quyền.</p>
          ) : (
            <ul className="flex flex-col gap-3 text-sm">
              {groupPermissions(permissions).map((g) => (
                <li key={g.feature}>
                  <b className="text-[13px]">{g.feature}</b>
                  <ul className="mt-1 flex flex-col gap-1">
                    {g.items.map((p) => (
                      <li
                        key={p.code}
                        className={eff.has(p.code) ? "flex gap-2" : "flex gap-2 text-[var(--muted)] line-through opacity-70"}
                      >
                        <Icon name={eff.has(p.code) ? "check" : "x"} className="mt-0.5 size-4 shrink-0" />
                        {p.label}
                      </li>
                    ))}
                  </ul>
                </li>
              ))}
            </ul>
          )}
        </Card>
      </div>
    </AdminShell>
  );
}
