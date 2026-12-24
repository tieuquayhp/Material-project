"use server";
import { revalidatePath } from "next/cache";
import { z } from "zod";
import { supabaseServer } from "@/lib/supabase/server";
import { companyFromSuffix, formatRequestNo, parseRequestNo } from "@/lib/domain/numbering";
import { fail, ok, type ActionResult } from "./result";
import { fromDbError } from "./db-error";

const schema = z.object({
  requestNo: z.string().trim().min(1, "Chưa nhập số phiếu"),
  companyId: z.string().uuid("Chưa chọn công ty"),
  requestDate: z.string().regex(/^\d{4}-\d{2}-\d{2}$/, "Chưa chọn ngày đề nghị"),
  workItemId: z.string().uuid().optional().or(z.literal("")),
  materials: z.string().trim().max(2000).default(""),
  expectedDate: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).optional().or(z.literal("")),
  deliveredDate: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).optional().or(z.literal("")),
});

/** Thêm phiếu nhanh: có ngày giao thì "Đã giao đủ", chưa có thì "Đã duyệt". Số phiếu gõ "128/TV", "04A/BĐMT"… */
export async function quickAddRequest(input: unknown): Promise<ActionResult<{ id: string; requestNo: string }>> {
  const p = schema.safeParse(input);
  if (!p.success) return fail("VALIDATION", p.error.issues[0]?.message);
  const sb = await supabaseServer();
  const { data: c } = await sb.from("companies").select("id, code, number_suffix, number_format").eq("id", p.data.companyId).single();
  if (!c) return fail("VALIDATION", "Không tìm thấy công ty");
  const num = { code: c.code as string, numberSuffix: (c.number_suffix as string) ?? c.code, numberAliases: [] as string[], numberFormat: (c.number_format as string | undefined) || undefined };
  const parsed = parseRequestNo(p.data.requestNo);
  if (!parsed) return fail("VALIDATION", "Số phiếu chưa đúng dạng, ví dụ 128/TV hoặc 04A/BĐVĐ");
  const same = companyFromSuffix(parsed.suffix, [num]);
  if (!same) return fail("VALIDATION", `Ký hiệu “${parsed.suffix}” không thuộc công ty đã chọn (cần ${num.numberSuffix})`);
  const base = formatRequestNo(parsed.seq, num);
  const requestNo = parsed.variant ? base.replace(String(parsed.seq), `${parsed.seq}${parsed.variant}`) : base;
  const { data, error } = await sb.rpc("quick_add_request", {
    p_company: p.data.companyId,
    p_request_no: requestNo,
    p_seq: parsed.seq,
    p_variant: parsed.variant,
    p_date: p.data.requestDate,
    p_work_item: p.data.workItemId || null,
    p_materials: p.data.materials,
    p_expected: p.data.expectedDate || null,
    p_delivered: p.data.deliveredDate || null,
  });
  if (error) {
    if (error.code === "23505") return fail("VALIDATION", `Số phiếu ${requestNo} đã có`);
    return fromDbError(error);
  }
  revalidatePath("/phieu");
  return ok({ id: data as string, requestNo });
}
