import "server-only";
import { supabaseServer } from "@/lib/supabase/server";

export type PermissionDef = { code: string; feature: string; label: string; sort_order: number };
export type RoleDef = {
  code: string;
  name: string;
  description: string;
  permissions: string[];
  is_system: boolean;
  sort_order: number;
};

// dùng tạm khi chưa chạy file SQL đợt 12 (bảng app_roles chưa có)
const LEGACY_ROLES: RoleDef[] = [
  { code: "admin", name: "Quản trị", description: "", permissions: [], is_system: true, sort_order: 1 },
  { code: "requester", name: "Lập phiếu", description: "", permissions: [], is_system: true, sort_order: 2 },
  { code: "approver", name: "Duyệt", description: "", permissions: [], is_system: true, sort_order: 3 },
  { code: "viewer", name: "Chỉ xem", description: "", permissions: [], is_system: true, sort_order: 4 },
];

/** Danh mục quyền và vai trò; ready=false nghĩa là CSDL chưa có phần Phân quyền */
export async function loadRoles() {
  const sb = await supabaseServer();
  const [{ data: perms, error: e1 }, { data: roles, error: e2 }] = await Promise.all([
    sb.from("app_permissions").select("code, feature, label, sort_order").order("sort_order"),
    sb.from("app_roles").select("code, name, description, permissions, is_system, sort_order").order("sort_order").order("name"),
  ]);
  const ready = !e1 && !e2;
  return {
    ready,
    permissions: (ready ? perms : []) as PermissionDef[],
    roles: (ready ? roles : LEGACY_ROLES) as RoleDef[],
  };
}

/** Nhóm quyền theo tính năng, giữ thứ tự */
export function groupPermissions(perms: PermissionDef[]) {
  const groups: { feature: string; items: PermissionDef[] }[] = [];
  for (const p of perms) {
    const g = groups.find((x) => x.feature === p.feature);
    if (g) g.items.push(p);
    else groups.push({ feature: p.feature, items: [p] });
  }
  return groups;
}

/** Quyền thực có của một người theo các vai trò được gán */
export function effectivePermissions(userRoles: string[], roles: RoleDef[], perms: PermissionDef[]) {
  if (userRoles.includes("admin")) return perms.map((p) => p.code);
  const set = new Set(roles.filter((r) => userRoles.includes(r.code)).flatMap((r) => r.permissions));
  return perms.map((p) => p.code).filter((c) => set.has(c));
}
