"use server";
import { revalidatePath } from "next/cache";
import { z } from "zod";
import { supabaseServer } from "@/lib/supabase/server";
import { fail, ok, type ActionResult } from "./result";
import { fromDbError } from "./db-error";

const kinds = z.enum([
  "pending_approval",
  "returned",
  "over_contract",
  "outside_contract",
  "contract_expiring",
  "tracking_import",
]);

/** Đánh dấu đã đọc: danh sách id, hoặc tất cả khi không truyền */
export async function markRead(ids?: number[]): Promise<ActionResult<number>> {
  const parsed = z.array(z.number().int().positive()).max(500).optional().safeParse(ids);
  if (!parsed.success) return fail("VALIDATION");
  const sb = await supabaseServer();
  const { data, error } = await sb.rpc("mark_notifications_read", { p_ids: parsed.data ?? null });
  if (error) return fromDbError(error);
  revalidatePath("/", "layout");
  return ok(Number(data ?? 0));
}

/** Bật/tắt nhận một loại thông báo của chính mình */
export async function setNotificationPref(
  kind: string,
  enabled: boolean,
): Promise<ActionResult<null>> {
  const k = kinds.safeParse(kind);
  if (!k.success || typeof enabled !== "boolean") return fail("VALIDATION");
  const sb = await supabaseServer();
  const { error } = await sb.rpc("set_notification_pref", { p_kind: k.data, p_enabled: enabled });
  if (error) return fromDbError(error);
  revalidatePath("/thong-bao");
  return ok(null);
}
