"use server";
import { revalidatePath } from "next/cache";
import { z } from "zod";
import { supabaseServer } from "@/lib/supabase/server";
import { fail, ok, type ActionResult } from "./result";
import { fromDbError } from "./db-error";

const uuid = z.string().uuid();
const lineSchema = z.object({
  requestLineId: uuid.nullish(),
  materialId: uuid.nullish(),
  name: z.string().trim().min(1, "Dòng vật tư cần có tên"),
  unit: z.string().trim().default(""),
  qtyOrdered: z.number().positive("Số lượng đặt phải lớn hơn 0"),
  unitPrice: z.number().nonnegative("Đơn giá không được âm").nullish(),
  note: z.string().trim().default(""),
});
const poSchema = z.object({
  poNo: z.string().trim().default(""),
  orderDate: z.string().min(1, "Cần ngày đặt"),
  expectedDate: z.string().nullish(),
  requestId: uuid.nullish(),
  companyId: uuid.nullish(),
  supplierId: z.string().uuid("Chọn nhà cung cấp"),
  note: z.string().trim().default(""),
  overConfirmed: z.boolean().default(false),
  lines: z.array(lineSchema).min(1, "Cần ít nhất một dòng vật tư"),
});
export type PoInput = z.input<typeof poSchema>;

function refresh(id: string, requestId?: string | null) {
  revalidatePath("/don-dat-hang");
  revalidatePath(`/don-dat-hang/${id}`);
  revalidatePath("/phieu");
  if (requestId) revalidatePath(`/phieu/${requestId}`);
}

export async function savePurchaseOrder(
  id: string | null,
  input: PoInput,
): Promise<ActionResult<{ id: string }>> {
  const parsed = poSchema.safeParse(input);
  if (!parsed.success) return fail("VALIDATION", parsed.error.issues[0]?.message);
  const p = parsed.data;
  const sb = await supabaseServer();
  const { data, error } = await sb.rpc("save_purchase_order", {
    p: {
      id: id ?? "",
      po_no: p.poNo,
      order_date: p.orderDate,
      expected_date: p.expectedDate ?? "",
      request_id: p.requestId ?? "",
      company_id: p.companyId ?? "",
      supplier_id: p.supplierId,
      note: p.note,
      over_confirmed: p.overConfirmed,
      lines: p.lines.map((l) => ({
        request_line_id: l.requestLineId ?? "",
        material_id: l.materialId ?? "",
        name: l.name,
        unit: l.unit,
        qty_ordered: l.qtyOrdered,
        unit_price: l.unitPrice ?? "",
        note: l.note,
      })),
    },
  });
  if (error) return fromDbError(error);
  refresh(data as string, p.requestId);
  return ok({ id: data as string });
}

export async function receivePurchaseOrder(
  id: string,
  lines: { id: string; qtyReceived: number }[],
): Promise<ActionResult<null>> {
  if (lines.some((l) => !(l.qtyReceived >= 0)))
    return fail("VALIDATION", "Số đã nhận không được âm");
  const sb = await supabaseServer();
  const { error } = await sb.rpc("receive_purchase_order", {
    p_id: id,
    p_lines: lines.map((l) => ({ id: l.id, qty_received: l.qtyReceived })),
  });
  if (error) return fromDbError(error);
  const { data } = await sb.from("purchase_orders").select("request_id").eq("id", id).single();
  refresh(id, data?.request_id);
  return ok(null);
}

export async function cancelPurchaseOrder(id: string): Promise<ActionResult<null>> {
  const sb = await supabaseServer();
  const { error } = await sb.rpc("cancel_purchase_order", { p_id: id });
  if (error) return fromDbError(error);
  const { data } = await sb.from("purchase_orders").select("request_id").eq("id", id).single();
  refresh(id, data?.request_id);
  return ok(null);
}

export async function reopenPurchaseOrder(id: string): Promise<ActionResult<null>> {
  const sb = await supabaseServer();
  const { error } = await sb.rpc("reopen_purchase_order", { p_id: id });
  if (error) return fromDbError(error);
  const { data } = await sb.from("purchase_orders").select("request_id").eq("id", id).single();
  refresh(id, data?.request_id);
  return ok(null);
}

/** Xoá hẳn đơn chưa nhận hàng (đơn đã nhận thì chỉ huỷ được) */
export async function deletePurchaseOrder(id: string): Promise<ActionResult<null>> {
  const sb = await supabaseServer();
  const { data } = await sb.from("purchase_orders").select("request_id").eq("id", id).single();
  const { error } = await sb.rpc("delete_purchase_order", { p_id: id });
  if (error) return fromDbError(error);
  refresh(id, data?.request_id);
  return ok(null);
}
