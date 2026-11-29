import { cookies } from "next/headers";
import { z } from "zod";
import { anonRest } from "@/lib/supabase/server";
import { SESSION_COOKIE, sessionCookieOptions, signSession } from "@/lib/db/session";
import { LOGIN_MESSAGES } from "@/lib/db/login-messages";

const Body = z.object({ email: z.string().trim().max(200), password: z.string().max(200) });


type Outcome = { ok: true } | { ok: false; code: string; status: number };

async function attempt(email: string, password: string, secure: boolean): Promise<Outcome> {
  const { data, error } = await anonRest()
    .rpc("app_login", { p_email: email, p_password: password })
    .maybeSingle<{ id: string | null; email: string | null; status: string }>();
  if (error) return { ok: false, code: "UNKNOWN", status: 503 };
  if (!data || data.status !== "OK" || !data.id) {
    const code = data?.status && LOGIN_MESSAGES[data.status] ? data.status : "INVALID";
    return { ok: false, code, status: 401 };
  }
  // phiên đăng nhập: cookie httpOnly, trình duyệt không đọc được
  const token = await signSession({ id: data.id, email: data.email ?? "" });
  (await cookies()).set(SESSION_COOKIE, token, sessionCookieOptions(secure));
  return { ok: true };
}

export async function POST(req: Request) {
  const url = new URL(req.url);
  const proto = req.headers.get("x-forwarded-proto") ?? url.protocol.replace(":", "");
  const secure = proto === "https";
  const isForm = (req.headers.get("content-type") ?? "").startsWith("application/x-www-form-urlencoded");

  if (!isForm) {
    const parsed = Body.safeParse(await req.json().catch(() => null));
    if (!parsed.success) return Response.json({ code: "INVALID", message: LOGIN_MESSAGES.INVALID }, { status: 400 });
    const r = await attempt(parsed.data.email, parsed.data.password, secure);
    if (!r.ok) return Response.json({ code: r.code, message: LOGIN_MESSAGES[r.code] }, { status: r.status });
    return Response.json({ ok: true });
  }

  // Form gửi trực tiếp (bấm trước khi trang tải xong JS): chỉ nhận từ chính trang này, trả về chuyển hướng
  const host = req.headers.get("x-forwarded-host") ?? req.headers.get("host");
  const origin = req.headers.get("origin");
  const back = (path: string) => new Response(null, { status: 303, headers: { location: path } });
  if (origin && host && new URL(origin).host !== host) return back("/dang-nhap?loi=INVALID");
  const form = await req.formData().catch(() => null);
  const parsed = Body.safeParse({ email: form?.get("email") ?? "", password: form?.get("password") ?? "" });
  if (!parsed.success) return back("/dang-nhap?loi=INVALID");
  const r = await attempt(parsed.data.email, parsed.data.password, secure);
  return back(r.ok ? "/tong-quan" : `/dang-nhap?loi=${r.code}`);
}
