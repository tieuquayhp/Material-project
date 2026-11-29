import { cookies } from "next/headers";
import { z } from "zod";
import { anonRest } from "@/lib/supabase/server";
import { SESSION_COOKIE, sessionCookieOptions, signSession } from "@/lib/db/session";

const Body = z.object({ email: z.string().trim().max(200), password: z.string().max(200) });

const MESSAGES: Record<string, string> = {
  INVALID: "Sai email hoặc mật khẩu.",
  LOCKED: "Đăng nhập sai quá nhiều lần. Vui lòng thử lại sau 15 phút.",
  DISABLED: "Tài khoản đã ngừng sử dụng. Liên hệ quản trị.",
};

export async function POST(req: Request) {
  const parsed = Body.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return Response.json({ code: "INVALID", message: MESSAGES.INVALID }, { status: 400 });
  const { data, error } = await anonRest()
    .rpc("app_login", { p_email: parsed.data.email, p_password: parsed.data.password })
    .maybeSingle<{ id: string | null; email: string | null; status: string }>();
  if (error) return Response.json({ code: "UNKNOWN", message: "Máy chủ dữ liệu chưa sẵn sàng, vui lòng thử lại." }, { status: 503 });
  if (!data || data.status !== "OK" || !data.id) {
    const code = data?.status && MESSAGES[data.status] ? data.status : "INVALID";
    return Response.json({ code, message: MESSAGES[code] }, { status: 401 });
  }
  const token = await signSession({ id: data.id, email: data.email ?? "" });
  const secure = new URL(req.url).protocol === "https:" || req.headers.get("x-forwarded-proto") === "https";
  (await cookies()).set(SESSION_COOKIE, token, sessionCookieOptions(secure));
  return Response.json({ ok: true });
}
