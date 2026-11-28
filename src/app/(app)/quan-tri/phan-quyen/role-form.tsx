import { saveRole } from "@/lib/actions/roles";
import { groupPermissions, type PermissionDef, type RoleDef } from "@/lib/roles";
import { AdminForm, Check } from "@/components/admin-form";
import { Field, inputCls } from "@/components/ui";

/** Form tạo/sửa vai trò: tên, mô tả, ô chọn quyền theo từng tính năng */
export function RoleForm({
  role,
  permissions,
  isNew,
}: {
  role: Pick<RoleDef, "code" | "name" | "description" | "permissions">;
  permissions: PermissionDef[];
  isNew?: boolean;
}) {
  return (
    <AdminForm action={saveRole} submitLabel={isNew ? "Tạo vai trò" : "Lưu"} className="flex flex-col gap-4">
      {isNew ? <input type="hidden" name="is_new" value="1" /> : <input type="hidden" name="code" value={role.code} />}
      <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
        <Field label="Tên vai trò">
          <input name="name" defaultValue={role.name} required className={inputCls} />
        </Field>
        {isNew && (
          <Field label="Mã vai trò" hint="Chữ thường không dấu, ví dụ: thu_kho. Không đổi được sau khi tạo">
            <input
              name="code"
              required
              pattern="[a-z][a-z0-9_]{1,39}"
              className={inputCls}
              autoComplete="off"
            />
          </Field>
        )}
        <Field label="Mô tả" className="sm:col-span-2">
          <input name="description" defaultValue={role.description} className={inputCls} />
        </Field>
      </div>
      <p className="text-xs text-[var(--muted)]">Chọn quyền ghi thì quyền xem của cùng mục tự được cấp.</p>
      <div className="grid grid-cols-1 gap-3 md:grid-cols-2">
        {groupPermissions(permissions).map((g) => (
          <fieldset key={g.feature} className="rounded-lg border border-[var(--line)] px-3 pt-1 pb-2">
            <legend className="px-1 text-sm font-semibold">{g.feature}</legend>
            <div className="flex flex-col">
              {g.items.map((p) => (
                <Check
                  key={p.code}
                  name="permissions"
                  value={p.code}
                  label={p.label}
                  defaultChecked={role.permissions.includes(p.code)}
                />
              ))}
            </div>
          </fieldset>
        ))}
      </div>
    </AdminForm>
  );
}
