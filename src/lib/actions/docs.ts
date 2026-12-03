"use server";
import { revalidatePath } from "next/cache";
import { z } from "zod";
import { supabaseServer } from "@/lib/supabase/server";
import { DOC_CFG, type DocKind } from "@/lib/docs";
import { fail, ok, type ActionResult } from "./result";
import { fromDbError } from "./db-error";

const optDate = z.union([z.string().regex(/^\d{4}-\d{2}-\d{2}$/), z.literal("")]).default("");
const base = {
  no: z.coerce.number().int("Số công văn phải là số nguyên").min(1, "Số công văn phải từ 1"),
  code: z.string().trim().default(""),
  content: z.string().trim().min(1, "Chưa nhập nội dung công văn"),
};
const denSchema = z.object({
  ...base,
  receivedDate: z.string().regex(/^\d{4}-\d{2}-\d{2}$/, "Chưa chọn ngày phát hành công văn đến"),
  issuer: z.string().trim().default(""),
  issuedDate: optDate,
});
const diSchema = z.object({
  ...base,
  issuedDate: z.string().regex(/^\d{4}-\d{2}-\d{2}$/, "Chưa chọn ngày phát hành công văn đi"),
  recipients: z.array(z.string().trim().min(1)).default([]),
});

/** Lưu văn bản (id rỗng = thêm mới). Chỉ BĐH/Quản trị ghi được — RLS kiểm tra lại ở DB. */
export async function saveDoc(kind: DocKind, id: string | null, input: unknown): Promise<ActionResult<{ id: string }>> {
  const sb = await supabaseServer();
  const cfg = DOC_CFG[kind];
  let row: Record<string, unknown>;
  let options: string[];
  if (kind === "den") {
    const p = denSchema.safeParse(input);
    if (!p.success) return fail("VALIDATION", p.error.issues[0]?.message);
    row = { no: p.data.no, received_date: p.data.receivedDate, issuer: p.data.issuer, code: p.data.code, issued_date: p.data.issuedDate || null, content: p.data.content };
    options = p.data.issuer ? [p.data.issuer] : [];
  } else {
    const p = diSchema.safeParse(input);
    if (!p.success) return fail("VALIDATION", p.error.issues[0]?.message);
    row = { no: p.data.no, issued_date: p.data.issuedDate, code: p.data.code, content: p.data.content, recipients: p.data.recipients };
    options = p.data.recipients;
  }
  const q = id
    ? sb.from(cfg.table).update(row).eq("id", id).select("id").single()
    : sb.from(cfg.table).insert(row).select("id").single();
  const { data, error } = await q;
  if (error) {
    if (error.code === "23505") return fail("VALIDATION", `Số ${row.no} đã được dùng cho một văn bản khác`);
    return fromDbError(error);
  }
  if (options.length) await sb.from("doc_options").upsert(options.map((value) => ({ kind, value })), { onConflict: "kind,value", ignoreDuplicates: true });
  revalidatePath("/van-ban", "layout");
  return ok({ id: data.id as string });
}

export async function deleteDoc(kind: DocKind, id: string): Promise<ActionResult<null>> {
  const sb = await supabaseServer();
  const { error } = await sb.from(DOC_CFG[kind].table).delete().eq("id", id);
  if (error) return fromDbError(error);
  revalidatePath("/van-ban", "layout");
  return ok(null);
}

/** Ghi dòng tệp đính kèm sau khi trình duyệt đã tải file lên kho doc-files/{id}/… */
export async function addDocFiles(
  kind: DocKind,
  docId: string,
  files: { path: string; name: string; mime: string; size: number }[],
): Promise<ActionResult<null>> {
  const sb = await supabaseServer();
  const fk = DOC_CFG[kind].fileFk;
  const { error } = await sb
    .from("doc_files")
    .insert(files.map((f) => ({ [fk]: docId, storage_path: f.path, file_name: f.name, mime: f.mime, size: f.size })));
  if (error) return fromDbError(error);
  revalidatePath("/van-ban", "layout");
  return ok(null);
}

/** Bỏ tệp khỏi văn bản (chỉ đánh dấu xoá, file gốc còn trong kho) */
export async function removeDocFile(fileId: string): Promise<ActionResult<null>> {
  const sb = await supabaseServer();
  const { error } = await sb.from("doc_files").update({ deleted_at: new Date().toISOString() }).eq("id", fileId);
  if (error) return fromDbError(error);
  revalidatePath("/van-ban", "layout");
  return ok(null);
}
