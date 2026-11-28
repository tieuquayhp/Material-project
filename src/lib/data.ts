import "server-only";
import { supabaseServer } from "@/lib/supabase/server";

export interface Me {
  id: string;
  email: string;
  fullName: string;
  position: string;
  roles: string[];
  unitName: string | null;
  companyId: string | null;
  seesAll: boolean;
}

export async function getMe(): Promise<Me | null> {
  const sb = await supabaseServer();
  const { data: auth } = await sb.auth.getUser();
  if (!auth.user) return null;
  const { data } = await sb
    .from("profiles")
    .select("full_name, position, roles, units(name, company_id, sees_all_companies)")
    .eq("id", auth.user.id)
    .single();
  const unit = (data?.units ?? null) as unknown as { name: string; company_id: string | null; sees_all_companies: boolean } | null;
  return {
    id: auth.user.id,
    email: auth.user.email ?? "",
    fullName: data?.full_name ?? "",
    position: data?.position ?? "",
    roles: data?.roles ?? [],
    unitName: unit?.name ?? null,
    companyId: unit?.company_id ?? null,
    seesAll: !!unit?.sees_all_companies || (data?.roles ?? []).includes("admin"),
  };
}

export const can = (me: Me | null, role: string) => !!me && (me.roles.includes(role) || me.roles.includes("admin"));

export interface Catalog {
  companies: { id: string; code: string; name: string }[];
  workItems: { id: string; name: string }[];
  materials: { id: string; code: string | null; name: string; unit: string; is_steel: boolean; steel_length_m: number | null; steel_unit_weight: number | null; aliases: string[] }[];
  /** người nhận hàng, địa điểm giao hàng do quản trị cấu hình */
  deliveryOptions: { id: string; kind: "receiver" | "place"; value: string; company_id: string | null; is_default: boolean }[];
}

export async function getCatalog(): Promise<Catalog> {
  const sb = await supabaseServer();
  const [c, w, m, d] = await Promise.all([
    sb.from("companies").select("id, code, name").eq("is_active", true).order("code"),
    sb.from("work_items").select("id, name").eq("is_active", true).order("name"),
    sb.from("materials").select("id, code, name, unit, is_steel, steel_length_m, steel_unit_weight, aliases").eq("is_active", true).order("name").limit(5000),
    sb.from("delivery_options").select("id, kind, value, company_id, is_default").eq("is_active", true).order("sort_order").order("value"),
  ]);
  return { companies: c.data ?? [], workItems: w.data ?? [], materials: m.data ?? [], deliveryOptions: d.data ?? [] };
}
