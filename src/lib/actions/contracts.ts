"use server";
import { revalidatePath } from "next/cache";
import { z } from "zod";
import { supabaseServer } from "@/lib/supabase/server";
import { fail, ok, type ActionResult } from "./result";
import { fromDbError } from "./db-error";

const uuid = z.string().uuid();
const optUuid = z.union([uuid, z.literal("")]).default("");
const optDate = z.string().trim().default("");
const lineSchema = z.object({
  materialId: z.string().uuid("Chọn vật tư cho từng dòng"),
  unit: z.string().trim().default(""),
  // để trống = không giới hạn khối lượng
  qty: z
    .string()
    .trim()
    .default("")
    .refine((v) => v === "" || Number(v.replace(",", ".")) > 0, "Khối lượng phải lớn hơn 0 hoặc để trống"),
  note: z.string().trim().default(""),
});
const contractSchema = z
  .object({
    contractNo: z.string().trim().min(1, "Cần số hợp đồng"),
    kind: z.enum(["framework", "sale", "appendix"]),
    parentId: optUuid,
    supplierId: z.string().uuid("Chọn nhà cung cấp"),
    signedDate: optDate,
    validFrom: optDate,
    validTo: optDate,
    note: z.string().trim().default(""),
    companyIds: z.array(uuid).default([]),
    lines: z.array(lineSchema).default([]),
  })
  .refine((c) => c.kind !== "appendix" || c.parentId !== "", { message: "Phụ lục cần chọn hợp đồng gốc" })
  .refine((c) => !c.validFrom || !c.validTo || c.validTo >= c.validFrom, {
    message: "Ngày hết hiệu lực phải sau ngày bắt đầu hiệu lực",
  })
  .refine((c) => new Set(c.lines.map((l) => l.materialId)).size === c.lines.length, {
    message: "Mỗi vật tư chỉ được một dòng trong hợp đồng",
  });
export type ContractInput = z.input<typeof contractSchema>;

function refresh(id?: string | null) {
  revalidatePath("/hop-dong");
  if (id) revalidatePath(`/hop-dong/${id}`);
  revalidatePath("/nha-cung-cap", "layout");
}

export async function saveContract(id: string | null, input: ContractInput): Promise<ActionResult<{ id: string }>> {
  const parsed = contractSchema.safeParse(input);
  if (!parsed.success) return fail("VALIDATION", parsed.error.issues[0]?.message);
  const c = parsed.data;
  const sb = await supabaseServer();
  const { data, error } = await sb.rpc("save_contract", {
    p: {
      id: id ?? "",
      contract_no: c.contractNo,
      kind: c.kind,
      parent_id: c.kind === "appendix" ? c.parentId : "",
      supplier_id: c.supplierId,
      signed_date: c.signedDate,
      valid_from: c.validFrom,
      valid_to: c.validTo,
      note: c.note,
      company_ids: c.companyIds,
      lines: c.lines.map((l) => ({
        material_id: l.materialId,
        unit: l.unit,
        qty: l.qty.replace(",", "."),
        note: l.note,
      })),
    },
  });
  if (error) return fromDbError(error);
  refresh(data as string);
  return ok({ id: data as string });
}

export async function cancelContract(id: string, reason: string): Promise<ActionResult<null>> {
  if (!uuid.safeParse(id).success) return fail("VALIDATION");
  if (!reason.trim()) return fail("VALIDATION", "Cần ghi lý do huỷ");
  const sb = await supabaseServer();
  const { error } = await sb.rpc("cancel_contract", { p_id: id, p_reason: reason.trim() });
  if (error) return fromDbError(error);
  refresh(id);
  return ok(null);
}

/** File scan được tải thẳng từ trình duyệt lên Storage (contract-files/{contractId}/…); ở đây chỉ đánh dấu xoá */
export async function deleteContractFile(fileId: string, contractId: string): Promise<ActionResult<null>> {
  if (!uuid.safeParse(fileId).success) return fail("VALIDATION");
  const sb = await supabaseServer();
  const { error } = await sb.rpc("delete_contract_file", { p_id: fileId });
  if (error) return fromDbError(error);
  refresh(contractId);
  return ok(null);
}

/** Gắn (hoặc bỏ gắn khi contractId rỗng) hợp đồng cho một đơn đặt hàng */
export async function linkPurchaseOrder(poId: string, contractId: string | null): Promise<ActionResult<null>> {
  if (!uuid.safeParse(poId).success || (contractId && !uuid.safeParse(contractId).success)) return fail("VALIDATION");
  const sb = await supabaseServer();
  const { error } = await sb.rpc("link_po_contract", { p_po: poId, p_contract: contractId || null });
  if (error) return fromDbError(error);
  revalidatePath(`/don-dat-hang/${poId}`);
  if (contractId) revalidatePath(`/hop-dong/${contractId}`);
  return ok(null);
}
