import { supabaseServer } from "@/lib/supabase/server";
import { storageError } from "@/lib/db/core";

export const dynamic = "force-dynamic";
const HARD_LIMIT = 60 * 1024 * 1024; // chặn cứng; giới hạn theo từng kho do DB kiểm tra

export async function POST(req: Request) {
  const sb = await supabaseServer();
  const { data: auth } = await sb.auth.getUser();
  if (!auth.user) return Response.json(storageError("NOT_ALLOWED"), { status: 401 });
  const q = new URL(req.url).searchParams;
  if (Number(req.headers.get("content-length") ?? 0) > HARD_LIMIT) return Response.json(storageError("FILE_TOO_LARGE"), { status: 413 });
  const bytes = new Uint8Array(await req.arrayBuffer());
  if (bytes.byteLength > HARD_LIMIT) return Response.json(storageError("FILE_TOO_LARGE"), { status: 413 });
  const { data, error } = await sb.storage
    .from(q.get("bucket") ?? "")
    .upload(q.get("path") ?? "", bytes, { contentType: req.headers.get("content-type") ?? "application/octet-stream" });
  if (error) return Response.json(error, { status: error.code === "NOT_ALLOWED" ? 403 : 400 });
  return Response.json(data);
}
