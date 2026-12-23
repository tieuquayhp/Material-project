"use server";
import { revalidatePath } from "next/cache";
import { z } from "zod";
import { supabaseServer } from "@/lib/supabase/server";
import { fail, ok, type ActionResult } from "./result";
import { fromDbError } from "./db-error";

const PAGE = "/ho-so-thanh-toan";
const dossierSchema = z.object({
  supplierId: z.string().uuid("Chưa chọn nhà cung cấp"),
  dot: z.string().trim().min(1, "Chưa nhập đợt thanh toán").max(40, "Tên đợt tối đa 40 ký tự"),
});
const fileSchema = z.object({
  path: z.string().min(3).max(500),
  name: z.string().trim().min(1).max(255),
  mime: z.string().default("application/pdf"),
  size: z.number().int().min(0),
});

/** Lưu hồ sơ (id null = thêm mới). Chỉ người có quyền payments.write ghi được — RLS kiểm tra lại ở DB. */
export async function saveDossier(id: string | null, input: unknown): Promise<ActionResult<{ id: string }>> {
  const p = dossierSchema.safeParse(input);
  if (!p.success) return fail("VALIDATION", p.error.issues[0]?.message);
  const sb = await supabaseServer();
  const row = { supplier_id: p.data.supplierId, dot: p.data.dot };
  const q = id
    ? sb.from("payment_dossiers").update(row).eq("id", id).select("id").single()
    : sb.from("payment_dossiers").insert(row).select("id").single();
  const { data, error } = await q;
  if (error) {
    if (error.code === "23505") return fail("VALIDATION", "Nhà cung cấp này đã có hồ sơ cho đợt này");
    return fromDbError(error);
  }
  revalidatePath(PAGE);
  return ok({ id: data.id as string });
}

/** Xoá hồ sơ cùng danh sách file (nhật ký ghi lại; file gốc còn trong kho) */
export async function deleteDossier(id: string): Promise<ActionResult<null>> {
  const sb = await supabaseServer();
  const { error } = await sb.from("payment_dossiers").delete().eq("id", id);
  if (error) return fromDbError(error);
  revalidatePath(PAGE);
  return ok(null);
}

/** Ghi dòng file sau khi trình duyệt đã tải PDF lên kho payment-files/{dossierId}/… */
export async function addDossierFiles(
  dossierId: string,
  kind: "payment" | "debt",
  files: { path: string; name: string; mime: string; size: number }[],
): Promise<ActionResult<null>> {
  const parsed = z.array(fileSchema).min(1).safeParse(files);
  if (!parsed.success || (kind !== "payment" && kind !== "debt")) return fail("VALIDATION");
  if (parsed.data.some((f) => !f.name.toLowerCase().endsWith(".pdf") || !f.path.startsWith(`${dossierId}/`)))
    return fail("VALIDATION", "Chỉ nhận file PDF của hồ sơ này");
  const sb = await supabaseServer();
  const { error } = await sb.from("payment_dossier_files").insert(
    parsed.data.map((f) => ({
      dossier_id: dossierId,
      kind,
      storage_path: f.path,
      file_name: f.name,
      mime: "application/pdf",
      size: f.size,
    })),
  );
  if (error) return fromDbError(error);
  revalidatePath(PAGE);
  return ok(null);
}

/** Bỏ file khỏi hồ sơ (chỉ đánh dấu xoá, file gốc còn trong kho) */
export async function removeDossierFile(fileId: string): Promise<ActionResult<null>> {
  const sb = await supabaseServer();
  const { error } = await sb.from("payment_dossier_files").update({ deleted_at: new Date().toISOString() }).eq("id", fileId);
  if (error) return fromDbError(error);
  revalidatePath(PAGE);
  return ok(null);
}
