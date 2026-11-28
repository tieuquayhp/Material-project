import "server-only";
import { supabaseServer } from "@/lib/supabase/server";
import type { CatalogMaterial } from "@/lib/domain/material-match";

/** Người dùng đã đăng nhập và danh mục vật tư đang dùng */
export async function loadMaterials(): Promise<CatalogMaterial[] | null> {
  const sb = await supabaseServer();
  const { data: auth } = await sb.auth.getUser();
  if (!auth.user) return null;
  const { data } = await sb
    .from("materials")
    .select("id, code, name, unit, aliases, is_steel, steel_length_m, steel_unit_weight")
    .eq("is_active", true)
    .order("name")
    .limit(5000);
  return (data ?? []) as CatalogMaterial[];
}
