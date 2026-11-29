import { z } from "zod";
import { supabaseServer } from "@/lib/supabase/server";
import { storageError } from "@/lib/db/core";

export const dynamic = "force-dynamic";
const Body = z.object({
  bucket: z.string().max(64),
  path: z.string().max(500),
  expiresIn: z.number().int().positive().max(86400).default(600),
  download: z.union([z.string().max(255), z.boolean(), z.null()]).optional(),
});

export async function POST(req: Request) {
  const sb = await supabaseServer();
  const { data: auth } = await sb.auth.getUser();
  if (!auth.user) return Response.json(storageError("NOT_ALLOWED"), { status: 401 });
  const p = Body.safeParse(await req.json().catch(() => null));
  if (!p.success) return Response.json(storageError("INVALID_PATH"), { status: 400 });
  const { data, error } = await sb.storage
    .from(p.data.bucket)
    .createSignedUrl(p.data.path, p.data.expiresIn, { download: p.data.download ?? undefined });
  if (error) return Response.json(error, { status: 404 });
  return Response.json(data);
}
