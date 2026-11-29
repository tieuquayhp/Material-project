"use server";
import { revalidatePath } from "next/cache";
import { z } from "zod";
import { supabaseServer } from "@/lib/supabase/server";
import { can, getMe } from "@/lib/data";
import { trackingPayloadSchema, type TrackingPreview } from "@/lib/tracking/types";
import { fail, ok, type ActionResult } from "./result";
import { fromDbError } from "./db-error";

// Nạp tracking (Quản trị > Nạp tracking). Kiểm tra quyền ở đây và trong hàm SQL.
async function guard() {
  const me = await getMe();
  return can(me, "tracking.import");
}

function refresh() {
  ["/quan-tri/nap-tracking", "/quan-tri/luy-ke", "/nha-cung-cap", "/hop-dong"].forEach((p) => revalidatePath(p, "layout"));
}

/** Gửi payload đã đọc ở trình duyệt, nhận bản xem trước (chưa ghi bảng thật) */
export async function previewTrackingImport(payload: unknown): Promise<ActionResult<TrackingPreview>> {
  if (!(await guard())) return fail("NOT_ALLOWED");
  const parsed = trackingPayloadSchema.safeParse(payload);
  if (!parsed.success) return fail("VALIDATION", `Dữ liệu tracking không hợp lệ: ${parsed.error.issues[0]?.message ?? ""}`);
  if (!parsed.data.debitLines.length) return fail("TRACKING_NO_FILES");
  const { data, error } = await (await supabaseServer()).rpc("tracking_import_stage", { p: parsed.data });
  if (error) return fromDbError(error);
  return ok(data as TrackingPreview);
}

const supplierMap = z.object({ importId: z.number().int(), items: z.array(z.object({ maNcc: z.string().min(1), supplierId: z.uuid() })) });
export async function confirmSupplierMap(input: z.input<typeof supplierMap>): Promise<ActionResult<TrackingPreview>> {
  if (!(await guard())) return fail("NOT_ALLOWED");
  const p = supplierMap.safeParse(input);
  if (!p.success) return fail("VALIDATION");
  const { data, error } = await (await supabaseServer()).rpc("tracking_map_suppliers", {
    p_import: p.data.importId,
    p: p.data.items,
  });
  if (error) return fromDbError(error);
  return ok(data as TrackingPreview);
}

const materialMap = z.object({
  importId: z.number().int(),
  items: z.array(z.object({ maNcc: z.string().min(1), itemName: z.string().min(1), materialId: z.uuid() })),
});
export async function confirmMaterialMap(input: z.input<typeof materialMap>): Promise<ActionResult<TrackingPreview>> {
  if (!(await guard())) return fail("NOT_ALLOWED");
  const p = materialMap.safeParse(input);
  if (!p.success) return fail("VALIDATION");
  const { data, error } = await (await supabaseServer()).rpc("tracking_map_materials", {
    p_import: p.data.importId,
    p: p.data.items,
  });
  if (error) return fromDbError(error);
  return ok(data as TrackingPreview);
}

const FILL = ["address", "tax_code", "contact_name", "contract_no"] as const;
const applyInput = z.object({
  importId: z.number().int(),
  nccInfo: z.array(z.object({ maNcc: z.string(), fill: z.array(z.enum(FILL)), createContract: z.boolean() })),
});
export type ApplySummary = Record<string, unknown>;

/** Ghi bản xem trước vào bảng thật (một transaction) */
export async function applyTrackingImport(input: z.input<typeof applyInput>): Promise<ActionResult<{ summary: ApplySummary }>> {
  if (!(await guard())) return fail("NOT_ALLOWED");
  const p = applyInput.safeParse(input);
  if (!p.success) return fail("VALIDATION");
  const { data, error } = await (await supabaseServer()).rpc("tracking_import_apply", {
    p_import: p.data.importId,
    p: { nccInfo: p.data.nccInfo },
  });
  if (error) return fromDbError(error);
  const r = data as { ok: boolean; error?: string; detail?: string; summary?: ApplySummary };
  if (!r.ok) {
    console.error("tracking_import_apply failed", r);
    return fail("UNKNOWN", `Không ghi được dữ liệu, chưa có thay đổi nào: ${r.error ?? ""}`);
  }
  refresh();
  return ok({ summary: r.summary ?? {} });
}

export async function discardTrackingImport(importId: number): Promise<ActionResult<null>> {
  if (!(await guard())) return fail("NOT_ALLOWED");
  const { error } = await (await supabaseServer()).rpc("tracking_import_discard", { p_import: importId });
  if (error && error.message !== "TRACKING_STALE") return fromDbError(error);
  return ok(null);
}

/** Đường dẫn tải file gốc của một lần nạp, hiệu lực 5 phút */
export async function getTrackingImportFile(importId: number): Promise<ActionResult<string>> {
  if (!(await guard())) return fail("NOT_ALLOWED");
  const sb = await supabaseServer();
  const { data: imp } = await sb.from("tracking_imports").select("storage_path, file_name").eq("id", importId).maybeSingle();
  if (!imp?.storage_path) return fail("TEMPLATE_NOT_FOUND", "Lần nạp này không lưu file gốc");
  const { data, error } = await sb.storage
    .from("tracking-imports")
    .createSignedUrl(imp.storage_path, 300, { download: imp.file_name || true });
  if (error || !data) return fail("UNKNOWN");
  return ok(data.signedUrl);
}
