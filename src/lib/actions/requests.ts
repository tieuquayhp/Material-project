"use server";
import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { supabaseServer } from "@/lib/supabase/server";
import { requestSchema, type RequestInput } from "@/lib/domain/request-schema";
import { fail, ok, type ActionResult } from "./result";
import { fromDbError } from "./db-error";

// contracts/server-actions.md → createRequest / updateRequest
export async function saveRequest(id: string | null, input: RequestInput): Promise<ActionResult<{ id: string; requestNo: string }>> {
  const parsed = requestSchema.safeParse(input);
  if (!parsed.success) return fail("VALIDATION", parsed.error.issues[0]?.message);
  const r = parsed.data;
  const payload = {
    request: {
      form_type: r.formType,
      company_id: r.companyId,
      request_date: r.requestDate,
      round_label: r.roundLabel,
      work_item_id: r.workItemId ?? "",
      requester_name: r.requesterName,
      requester_position: r.requesterPosition,
      addressees: r.addressees,
      delivery_place: r.deliveryPlace,
      receiver_name: r.receiverName,
      debit_company_text: r.debitCompanyText,
      expected_date: r.expectedDate ?? "",
      note: r.note,
    },
    lines: r.lines.map((l) => ({
      material_id: l.materialId ?? "",
      name: l.name,
      unit: l.unit,
      qty_requested: l.qtyRequested,
      spec_text: l.specText,
      purpose: l.purpose,
      needed_date: l.neededDate ?? "",
      design_qty_t: l.designQtyT ?? "",
      bar_length_m: l.barLengthM ?? "",
      unit_weight: l.unitWeight ?? "",
      stock_pcs: l.stockPcs ?? "",
      stock_kg: l.stockKg ?? "",
    })),
  };
  const sb = await supabaseServer();
  const { data, error } = await sb.rpc("save_request", { p_id: id, p: payload });
  if (error) return fromDbError(error);
  revalidatePath("/phieu");
  return ok({ id: data.id as string, requestNo: (data.request_no as string | null) ?? "" });
}

async function rpc(fn: string, args: Record<string, unknown>, id: string): Promise<ActionResult<null>> {
  const sb = await supabaseServer();
  const { error } = await sb.rpc(fn, args);
  if (error) return fromDbError(error);
  revalidatePath("/phieu");
  revalidatePath(`/phieu/${id}`);
  revalidatePath("/cho-duyet");
  return ok(null);
}

export const submitRequest = async (id: string) => rpc("submit_request", { p_request: id }, id);

export async function cancelRequest(id: string, reason: string) {
  return rpc("cancel_request", { p_id: id, p_reason: reason }, id);
}

export async function approveStep(id: string, comment: string, approvedQty: Record<string, number> | null) {
  return rpc("approve_request", { p_request: id, p_comment: comment, p_qty: approvedQty && Object.keys(approvedQty).length ? approvedQty : null }, id);
}

export async function returnRequest(id: string, reason: string) {
  if (!reason.trim()) return fail("VALIDATION", "Cần nhập lý do trả lại");
  return rpc("return_request", { p_request: id, p_reason: reason }, id);
}

export async function signOut() {
  const sb = await supabaseServer();
  await sb.auth.signOut();
  redirect("/dang-nhap");
}

/** Vào số + ngày chính thức cho phiếu đã duyệt xong — chỉ người có quyền "Vào số phiếu" (kiểm tra lại trong hàm DB). */
export async function setRequestNumber(id: string, no: string, date: string): Promise<ActionResult<null>> {
  const n = no.trim().toUpperCase();
  if (!/^[0-9]{1,6}[A-Z]{0,3}$/.test(n)) return fail("INVALID_REQUEST_NO");
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date)) return fail("VALIDATION", "Chưa chọn ngày phiếu");
  const sb = await supabaseServer();
  const { error } = await sb.rpc("set_request_number", { p_id: id, p_no: n, p_date: date });
  if (error) return fromDbError(error);
  revalidatePath("/phieu");
  revalidatePath(`/phieu/${id}`);
  revalidatePath("/don-dat-hang");
  return ok(null);
}

/** Xoá phiếu — chỉ Quản trị (kiểm tra lại trong hàm DB). Dòng vật tư, bước duyệt, mục đính kèm xoá theo; file gốc vẫn nằm trong kho lưu trữ. */
export async function deleteRequest(id: string): Promise<ActionResult<null>> {
  const sb = await supabaseServer();
  const { error } = await sb.rpc("delete_request", { p_id: id });
  if (error) return fromDbError(error);
  revalidatePath("/phieu");
  revalidatePath("/cho-duyet");
  return ok(null);
}
