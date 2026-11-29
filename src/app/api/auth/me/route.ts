import { cookies } from "next/headers";
import { SESSION_COOKIE, verifySession } from "@/lib/db/session";

export async function GET() {
  const s = await verifySession((await cookies()).get(SESSION_COOKIE)?.value);
  return Response.json({ user: s ? { id: s.id, email: s.email } : null }, { headers: { "cache-control": "no-store" } });
}
