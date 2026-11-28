import { vi, type ErrorCode } from "@/lib/i18n/vi";
import { fail } from "./result";

/** Chuyển lỗi Postgres/PostgREST thành thông báo tiếng Việt. */
export function fromDbError(e: { code?: string; message?: string; details?: string | null } | null | undefined) {
  if (!e) return fail("UNKNOWN");
  const msg = (e.message ?? "").trim();
  if (msg in vi.errors) return fail(msg as ErrorCode, e.details ? `${vi.errors[msg as ErrorCode]}: ${e.details}` : undefined);
  if (e.code === "23505") return fail("DUPLICATE_NO");
  if (e.code === "42501") return fail("NOT_ALLOWED");
  if (e.code === "23514" && msg.includes("approved_le_requested")) return fail("QTY_EXCEEDS_REQUESTED");
  console.error("DB error", e);
  return fail("UNKNOWN");
}
