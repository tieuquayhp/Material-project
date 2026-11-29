import "server-only";
import { supabaseServer } from "@/lib/supabase/server";
import { getCatalog } from "@/lib/data";

/** Danh mục cho form hợp đồng: NCC, công ty, vật tư, hợp đồng gốc chọn được cho phụ lục */
export async function loadContractFormData(excludeId?: string) {
  const sb = await supabaseServer();
  const [cat, s, par] = await Promise.all([
    getCatalog(),
    sb.from("suppliers").select("id, name").eq("is_active", true).order("name").limit(5000),
    sb.from("supplier_contracts").select("id, contract_no, supplier_id").neq("kind", "appendix").is("cancelled_at", null).order("contract_no"),
  ]);
  return {
    companies: cat.companies,
    materials: cat.materials.map((m) => ({ id: m.id, code: m.code, name: m.name, unit: m.unit })),
    suppliers: s.data ?? [],
    parents: (par.data ?? []).filter((c) => c.id !== excludeId),
  };
}

/** Hợp đồng gắn được vào đơn đặt hàng: chưa huỷ, chưa hết hiệu lực (giữ hợp đồng đang gắn dù đã hết hạn).
 *  Trả null nếu chưa chạy update-16 hoặc người dùng không xem được hợp đồng. */
export async function loadPoContracts(currentId?: string | null) {
  const sb = await supabaseServer();
  const [{ data, error }, { data: comps }] = await Promise.all([
    sb.from("supplier_contracts_v").select("id, contract_no, supplier_id, status, kind, parent_no").order("contract_no"),
    sb.from("supplier_contract_companies").select("contract_id, company_id"),
  ]);
  if (error) return null;
  const byContract = new Map<string, string[]>();
  (comps ?? []).forEach((x) => byContract.set(x.contract_id, [...(byContract.get(x.contract_id) ?? []), x.company_id]));
  const note: Record<string, string> = { expiring: " (sắp hết hạn)", expired: " (hết hiệu lực)", not_started: " (chưa hiệu lực)" };
  return (data ?? [])
    .filter((c) => c.id === currentId || (c.status !== "cancelled" && c.status !== "expired"))
    .map((c) => ({
      id: c.id as string,
      contract_no: c.contract_no as string,
      supplier_id: c.supplier_id as string,
      company_ids: byContract.get(c.id) ?? [],
      label: `${c.contract_no}${c.kind === "appendix" ? ` (phụ lục ${c.parent_no ?? ""})` : ""}${note[c.status] ?? ""}`,
    }));
}

/** Hợp đồng đang gắn với một đơn (null nếu chưa có cột contract_id) */
export async function poContractId(poId: string) {
  const { data, error } = await (await supabaseServer()).from("purchase_orders").select("contract_id").eq("id", poId).maybeSingle();
  return error ? null : ((data?.contract_id as string | null) ?? null);
}
