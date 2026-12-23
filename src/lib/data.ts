import "server-only";
import { cache } from "react";
import { supabaseServer } from "@/lib/supabase/server";

export interface Me {
  id: string;
  email: string;
  fullName: string;
  position: string;
  roles: string[];
  /** quyền theo tính năng, ví dụ "requests.write" (xem bảng app_permissions) */
  perms: string[];
  unitName: string | null;
  companyId: string | null;
  seesAll: boolean;
}

/** Người đang đăng nhập; cache trong một lần render để layout, tab và trang dùng chung */
export const getMe = cache(async (): Promise<Me | null> => {
  const sb = await supabaseServer();
  const { data: auth } = await sb.auth.getUser();
  if (!auth.user) return null;
  // quyền tính trên CSDL; khi chưa chạy file SQL đợt 12 thì suy ra từ vai trò cũ
  const [{ data }, { data: perms, error: permErr }] = await Promise.all([
    sb
      .from("profiles")
      .select("full_name, position, roles, units(name, company_id, sees_all_companies)")
      .eq("id", auth.user.id)
      .single(),
    sb.rpc("my_permissions"),
  ]);
  const roles: string[] = data?.roles ?? [];
  const myPerms = !permErr && Array.isArray(perms) ? (perms as string[]) : legacyPerms(roles);
  const unit = (data?.units ?? null) as unknown as { name: string; company_id: string | null; sees_all_companies: boolean } | null;
  return {
    id: auth.user.id,
    email: auth.user.email ?? "",
    fullName: data?.full_name ?? "",
    position: data?.position ?? "",
    roles: data?.roles ?? [],
    perms: myPerms,
    unitName: unit?.name ?? null,
    companyId: unit?.company_id ?? null,
    seesAll:
      !!unit?.sees_all_companies ||
      roles.includes("admin") ||
      myPerms.includes("*") ||
      myPerms.includes("scope.all_companies"),
  };
});

export type Perm =
  | "requests.view"
  | "requests.write"
  | "requests.approve"
  | "requests.number"
  | "po.view"
  | "po.write"
  | "materials.view"
  | "materials.write"
  | "gate.view"
  | "gate.write"
  | "scope.all_companies"
  | "admin.users"
  | "admin.roles"
  | "admin.workflows"
  | "admin.catalog"
  | "contracts.view"
  | "contracts.write"
  | "docs.view"
  | "docs.write"
  | "payments.view"
  | "payments.write"
  | "tracking.import"
  | "volume.view";

const LEGACY: Record<string, Perm[]> = {
  viewer: ["requests.view", "po.view", "materials.view", "gate.view"],
  requester: ["requests.view", "requests.write", "po.view", "po.write", "materials.view", "gate.view", "gate.write"],
  approver: ["requests.view", "requests.approve", "po.view", "materials.view", "gate.view"],
};
function legacyPerms(roles: string[]): string[] {
  if (roles.includes("admin")) return ["*"];
  return Array.from(new Set(roles.flatMap((r) => LEGACY[r] ?? [])));
}

/** Có quyền p không (vai trò Quản trị luôn có mọi quyền) */
export const can = (me: Me | null, p: Perm) =>
  !!me && (me.roles.includes("admin") || me.perms.includes("*") || me.perms.includes(p));
export const isAdmin = (me: Me | null) => !!me?.roles.includes("admin");
/** Được làm việc với mọi công ty (chọn công ty khi lập chứng từ) */
export const allCompanies = (me: Me | null) => can(me, "scope.all_companies");
/** Được ghi chứng từ của công ty companyId cho tính năng f */
export const canWriteFor = (me: Me | null, f: "requests" | "po" | "gate", companyId: string | null | undefined) =>
  can(me, `${f}.write`) && (allCompanies(me) || (!!companyId && me?.companyId === companyId));
/** Có ít nhất một quyền quản trị */
export const canAdmin = (me: Me | null) =>
  isAdmin(me) || (["admin.users", "admin.roles", "admin.workflows", "admin.catalog", "tracking.import"] as const).some((p) => can(me, p));

export interface Catalog {
  companies: { id: string; code: string; name: string; number_suffix?: string; number_format?: string }[];
  workItems: { id: string; name: string }[];
  materials: { id: string; code: string | null; name: string; unit: string; is_steel: boolean; steel_length_m: number | null; steel_unit_weight: number | null; aliases: string[] }[];
  /** người nhận hàng, địa điểm giao hàng do quản trị cấu hình */
  deliveryOptions: { id: string; kind: "receiver" | "place"; value: string; company_id: string | null; is_default: boolean }[];
}

/** Chỉ công ty + hạng mục (cho ô lọc ở trang danh sách) — nhẹ hơn getCatalog vì không tải cả nghìn vật tư */
export const getFilterLists = cache(async (): Promise<Pick<Catalog, "companies" | "workItems">> => {
  const sb = await supabaseServer();
  const [c, w] = await Promise.all([
    sb.from("companies").select("id, code, name").eq("is_active", true).order("code"),
    sb.from("work_items").select("id, name").eq("is_active", true).order("name"),
  ]);
  return { companies: c.data ?? [], workItems: w.data ?? [] };
});

/** Số phiếu đang chờ người dùng duyệt — cache trong một lần render (layout và tab phụ dùng chung) */
export const getPendingCount = cache(async (): Promise<number> => {
  const { data } = await (await supabaseServer()).rpc("my_pending_requests");
  return Array.isArray(data) ? data.length : 0;
});

export async function getCatalog(): Promise<Catalog> {
  const sb = await supabaseServer();
  const [c, w, m, d] = await Promise.all([
    sb.from("companies").select("id, code, name, number_suffix, number_format").eq("is_active", true).order("code"),
    sb.from("work_items").select("id, name").eq("is_active", true).order("name"),
    sb.from("materials").select("id, code, name, unit, is_steel, steel_length_m, steel_unit_weight, aliases").eq("is_active", true).order("name").limit(5000),
    sb.from("delivery_options").select("id, kind, value, company_id, is_default").eq("is_active", true).order("sort_order").order("value"),
  ]);
  return { companies: c.data ?? [], workItems: w.data ?? [], materials: m.data ?? [], deliveryOptions: d.data ?? [] };
}
