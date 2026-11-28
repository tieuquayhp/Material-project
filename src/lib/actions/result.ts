import { vi, type ErrorCode } from "@/lib/i18n/vi";

export type ActionResult<T> = { ok: true; data: T } | { ok: false; code: ErrorCode; message: string };

export const ok = <T>(data: T): ActionResult<T> => ({ ok: true, data });
export const fail = (code: ErrorCode, message?: string): ActionResult<never> => ({
  ok: false,
  code,
  message: message ?? vi.errors[code],
});
