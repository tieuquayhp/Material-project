import { Check } from "@/components/admin-form";
import { inputCls } from "@/components/ui";
import type { RoleDef } from "@/lib/roles";

export type UserRow = {
  id: string;
  email: string;
  full_name: string;
  position: string;
  unit_id: string | null;
  roles: string[];
  is_active: boolean;
  last_sign_in_at: string | null;
  created_at?: string | null;
};
export type UnitOpt = { id: string; name: string; company_id: string | null };

export function UnitSelect({ units, value }: { units: UnitOpt[]; value?: string | null }) {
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

/** Ô chọn vai trò; vai trò Quản trị chỉ quản trị mới gán được */
export function RoleChecks({
  roles,
  value,
  canGrantAdmin,
}: {
  roles: RoleDef[];
  value: string[];
  canGrantAdmin: boolean;
}) {
  return (
    <fieldset className="flex flex-col gap-1">
      <legend className="mb-1 text-[13px] font-medium text-[var(--muted)]">Vai trò</legend>
      <div className="grid grid-cols-1 gap-x-4 sm:grid-cols-2">
        {roles
          .filter((r) => r.code !== "admin" || canGrantAdmin || value.includes("admin"))
          .map((r) => (
            <span key={r.code} className="flex flex-col">
              <Check name="roles" value={r.code} label={r.name} defaultChecked={value.includes(r.code)} />
              {r.description && <span className="-mt-2 mb-1 pl-6 text-xs text-[var(--muted)]">{r.description}</span>}
            </span>
          ))}
      </div>
    </fieldset>
  );
}

export const roleName = (roles: RoleDef[], code: string) => roles.find((r) => r.code === code)?.name ?? code;

export function LockedBadge() {
  return (
    <span className="rounded-full bg-red-500/12 px-2 py-0.5 text-xs font-semibold text-red-700 dark:text-red-300">
      Đã khoá
    </span>
  );
}

export const fmtTime = (s: string | null | undefined) =>
  s
    ? new Date(s).toLocaleString("vi-VN", {
        timeZone: "Asia/Ho_Chi_Minh",
        day: "2-digit",
        month: "2-digit",
        year: "numeric",
        hour: "2-digit",
        minute: "2-digit",
      })
    : "chưa đăng nhập";
