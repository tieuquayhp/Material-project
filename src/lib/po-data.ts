import "server-only";
import { supabaseServer } from "@/lib/supabase/server";
import type { PoFormRequestLine } from "@/lib/po-form-types";

export type PoLine = {
  id: string;
  line_no: number;
  request_line_id: string | null;
  material_id: string | null;
  name: string;
  unit: string;
  qty_ordered: number;
  qty_received: number;
  unit_price: number | null;
  note: string;
};
export type PoRow = {
  id: string;
  po_no: string;
  order_date: string;
  expected_date: string | null;
  company_id: string;
  request_id: string | null;
  supplier_id: string;
  note: string;
  status: "open" | "received" | "cancelled";
  print_info: Record<string, string>;
  created_at: string;
  suppliers: { id: string; code: string | null; name: string } | null;
  companies: { name: string } | null;
  requests: { id: string; request_no: string | null; status: string } | null;
  purchase_order_lines: PoLine[];
};
export const PO_SELECT =
  "id, po_no, order_date, expected_date, company_id, request_id, supplier_id, note, status, print_info, created_at, suppliers(id, code, name), companies(name), requests(id, request_no, status), purchase_order_lines(*)";

/** Dữ liệu dựng form lập/sửa đơn: danh mục NCC, vật tư, phiếu gốc và số đã đặt ở đơn khác */
export async function loadPoFormData(requestId: string | null, excludePoId: string | null) {
  const sb = await supabaseServer();
  const [{ data: suppliers }, { data: materials }, { data: offers }, { data: companies }] =
    await Promise.all([
      sb.from("suppliers").select("id, code, name").eq("is_active", true).order("name"),
      sb.from("materials").select("id, name, unit").eq("is_active", true).order("name").limit(5000),
      sb.from("supplier_materials").select("supplier_id, material_id, unit_price").limit(10000),
      sb.from("companies").select("id, name").order("code"),
    ]);
  const offerMap: Record<string, string[]> = {};
  // đơn giá theo "ncc:vật tư" để điền sẵn khi chọn vật tư
  const prices: Record<string, number> = {};
  for (const o of offers ?? []) {
    (offerMap[o.supplier_id] ??= []).push(o.material_id);
    if (o.unit_price != null) prices[`${o.supplier_id}:${o.material_id}`] = Number(o.unit_price);
  }

  let request: {
    id: string;
    no: string;
    company: string;
    status: string;
    companyId: string;
    lines: PoFormRequestLine[];
  } | null = null;
  if (requestId) {
    const { data: r } = await sb
      .from("requests")
      .select(
        "id, request_no, status, company_id, companies(name), request_lines(id, line_no, name, unit, material_id, qty_requested, qty_approved)",
      )
      .eq("id", requestId)
      .order("line_no", { referencedTable: "request_lines" })
      .single();
    if (r) {
      // số đã đặt theo dòng phiếu ở các đơn còn hiệu lực, trừ đơn đang sửa
      let q = sb
        .from("purchase_order_lines")
        .select("request_line_id, qty_ordered, purchase_orders!inner(id, status)")
        .eq("purchase_orders.request_id", requestId)
        .neq("purchase_orders.status", "cancelled");
      if (excludePoId) q = q.neq("purchase_orders.id", excludePoId);
      const { data: ordered } = await q;
      const sum = new Map<string, number>();
      for (const o of ordered ?? [])
        if (o.request_line_id)
          sum.set(o.request_line_id, (sum.get(o.request_line_id) ?? 0) + Number(o.qty_ordered));
      type RL = {
        id: string;
        line_no: number;
        name: string;
        unit: string;
        material_id: string | null;
        qty_requested: number | null;
        qty_approved: number | null;
      };
      request = {
        id: r.id,
        no: r.request_no ?? "chưa có số",
        status: r.status,
        companyId: r.company_id,
        company: (r.companies as unknown as { name: string } | null)?.name ?? "",
        lines: ((r.request_lines ?? []) as RL[]).map((l) => ({
          id: l.id,
          lineNo: l.line_no,
          name: l.name,
          unit: l.unit,
          materialId: l.material_id,
          cap: l.qty_approved ?? l.qty_requested,
          orderedElsewhere: sum.get(l.id) ?? 0,
        })),
      };
    }
  }
  return {
    suppliers: suppliers ?? [],
    materials: materials ?? [],
    offers: offerMap,
    prices,
    companies: companies ?? [],
    request,
  };
}
