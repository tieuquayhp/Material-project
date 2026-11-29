import { cookies } from "next/headers";
import { restUrl } from "@/lib/supabase/server";
import { SESSION_COOKIE, verifySession } from "@/lib/db/session";
import { forwardRequestHeaders, forwardResponseHeaders, restTarget } from "@/lib/db/proxy";

export const dynamic = "force-dynamic";

async function handle(req: Request, ctx: { params: Promise<{ path: string[] }> }) {
  const token = (await cookies()).get(SESSION_COOKIE)?.value ?? null;
  const s = await verifySession(token);
  if (!s) return Response.json({ code: "NOT_ALLOWED", message: "Phiên đăng nhập đã hết, vui lòng đăng nhập lại." }, { status: 401 });
  const target = restTarget(restUrl(), (await ctx.params).path, new URL(req.url).search);
  if (!target) return Response.json({ code: "NOT_FOUND", message: "Đường dẫn không hợp lệ" }, { status: 404 });
  const hasBody = !["GET", "HEAD"].includes(req.method);
  const res = await fetch(target, {
    method: req.method,
    headers: forwardRequestHeaders(req.headers, token),
    body: hasBody ? await req.arrayBuffer() : undefined,
    cache: "no-store",
  });
  return new Response(req.method === "HEAD" ? null : res.body, { status: res.status, headers: forwardResponseHeaders(res.headers) });
}

export { handle as GET, handle as POST, handle as PATCH, handle as PUT, handle as DELETE, handle as HEAD };
