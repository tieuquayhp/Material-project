import { supabaseServer } from "@/lib/supabase/server";
import { createUser, updateUser } from "@/lib/actions/admin";
import { AdminForm, Check } from "@/components/admin-form";
import { Icon } from "@/components/icons";
import { Alert, Card, Field, inputCls } from "@/components/ui";
import { AdminShell } from "../admin-guard";

type U = {
  id: string;
  email: string;
  full_name: string;
  position: string;
  unit_id: string | null;
  roles: string[];
  is_active: boolean;
  last_sign_in_at: string | null;
};
const ROLE_LABEL: [string, string][] = [
  ["requester", "Lập phiếu"],
  ["approver", "Duyệt"],
  ["viewer", "Chỉ xem"],
  ["admin", "Quản trị"],
];

function UnitSelect({
  units,
  value,
}: {
  units: { id: string; name: string }[];
  value?: string | null;
}) {
  return (
    <select name="unit_id" defaultValue={value ?? ""} className={inputCls}>
      <option value="">— Chưa gán —</option>
      {units.map((u) => (
        <option key={u.id} value={u.id}>
          {u.name}
        </option>
      ))}
    </select>
  );
}

export default async function UsersPage() {
  const sb = await supabaseServer();
  const [{ data: users, error }, { data: units }] = await Promise.all([
    sb.rpc("admin_list_users"),
    sb.from("units").select("id, name").order("name"),
  ]);
  const list = (users ?? []) as U[];
  const us = units ?? [];

  return (
    <AdminShell title="Người dùng">
      <p className="text-sm text-[var(--muted)]">
        Người dùng thuộc đơn vị của một công ty chỉ thấy phiếu của công ty đó. Người duyệt bước “Chỉ
        huy trưởng” cần vai trò Duyệt và thuộc đơn vị của công ty đề nghị.
      </p>
      {error && (
        <Alert>
          {error.message === "NOT_ALLOWED"
            ? "Chỉ quản trị mới xem được"
            : "Chưa chạy file cập nhật SQL đợt 3 trên Supabase"}
        </Alert>
      )}

      <Card>
        <h2 className="mb-3 text-base font-semibold">Thêm người dùng</h2>
        <AdminForm action={createUser} submitLabel="Tạo tài khoản" resetOnOk>
          <div className="grid grid-cols-1 gap-2 sm:grid-cols-2">
            <Field label="Email đăng nhập">
              <input name="email" type="email" required className={inputCls} />
            </Field>
            <Field label="Mật khẩu ban đầu" hint="Ít nhất 8 ký tự, báo riêng cho người dùng">
              <input
                name="password"
                type="text"
                required
                minLength={8}
                className={inputCls}
                autoComplete="off"
              />
            </Field>
            <Field label="Họ tên">
              <input name="full_name" required className={inputCls} />
            </Field>
            <Field label="Chức vụ">
              <input name="position" className={inputCls} />
            </Field>
            <Field label="Đơn vị">
              <UnitSelect units={us} />
            </Field>
          </div>
          <div className="flex flex-wrap gap-x-4">
            {ROLE_LABEL.map(([v, l]) => (
              <Check key={v} name="roles" value={v} label={l} defaultChecked={v === "requester"} />
            ))}
          </div>
        </AdminForm>
      </Card>

      <ul className="flex flex-col gap-2">
        {list.map((u) => (
          <li key={u.id}>
            <Card>
              <details className="group">
                <summary className="flex min-h-10 items-center justify-between gap-3">
                  <span className="min-w-0">
                    <span className="flex flex-wrap items-center gap-2">
                      <b>{u.full_name || u.email}</b>
                      {!u.is_active && (
                        <span className="rounded-full bg-red-500/12 px-2 py-0.5 text-xs font-semibold text-red-700 dark:text-red-300">
                          Đã khoá
                        </span>
                      )}
                    </span>
                    <span className="block truncate text-xs text-[var(--muted)]">
                      {u.email} · {us.find((x) => x.id === u.unit_id)?.name ?? "chưa gán đơn vị"} ·{" "}
                      {u.roles.map((r) => ROLE_LABEL.find(([v]) => v === r)?.[1] ?? r).join(", ")}
                    </span>
                  </span>
                  <Icon
                    name="down"
                    className="size-4 text-[var(--muted)] transition-transform group-open:rotate-180"
                  />
                </summary>
                <AdminForm action={updateUser} className="mt-3 flex flex-col gap-2">
                  <input type="hidden" name="id" value={u.id} />
                  <div className="grid grid-cols-1 gap-2 sm:grid-cols-2">
                    <Field label="Họ tên">
                      <input name="full_name" defaultValue={u.full_name} className={inputCls} />
                    </Field>
                    <Field label="Chức vụ">
                      <input name="position" defaultValue={u.position} className={inputCls} />
                    </Field>
                    <Field label="Đơn vị">
                      <UnitSelect units={us} value={u.unit_id} />
                    </Field>
                    <Field label="Đặt lại mật khẩu" hint="Để trống nếu không đổi">
                      <input
                        name="password"
                        type="text"
                        minLength={8}
                        className={inputCls}
                        autoComplete="off"
                      />
                    </Field>
                  </div>
                  <div className="flex flex-wrap gap-x-4">
                    {ROLE_LABEL.map(([v, l]) => (
                      <Check
                        key={v}
                        name="roles"
                        value={v}
                        label={l}
                        defaultChecked={u.roles.includes(v)}
                      />
                    ))}
                    <Check name="is_active" label="Đang hoạt động" defaultChecked={u.is_active} />
                  </div>
                </AdminForm>
              </details>
            </Card>
          </li>
        ))}
      </ul>
    </AdminShell>
  );
}
