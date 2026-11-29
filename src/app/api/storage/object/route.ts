import { Readable } from "node:stream";
import { verifyFileToken } from "@/lib/db/session";
import { contentDisposition, mimeOf, openObject, safeFilePath } from "@/lib/db/files";

export const dynamic = "force-dynamic";

// Tải/xem file bằng liên kết ký có hạn (do /api/storage/sign cấp sau khi đã kiểm quyền)
export async function GET(req: Request) {
  const c = await verifyFileToken(new URL(req.url).searchParams.get("t"));
  if (!c) return new Response("Liên kết đã hết hạn hoặc không hợp lệ.", { status: 403, headers: { "content-type": "text/plain; charset=utf-8" } });
  const full = safeFilePath(c.b, c.p);
  const f = full ? await openObject(full) : null;
  if (!f) return new Response("Không tìm thấy file.", { status: 404, headers: { "content-type": "text/plain; charset=utf-8" } });
  const name = c.dl ?? c.p.split("/").pop() ?? "file";
  return new Response(Readable.toWeb(f.stream) as ReadableStream, {
    headers: {
      "content-type": mimeOf(c.p),
      "content-length": String(f.size),
      "content-disposition": contentDisposition(c.dl ? "attachment" : "inline", name),
      "cache-control": "private, max-age=300",
      "x-content-type-options": "nosniff",
    },
  });
}
