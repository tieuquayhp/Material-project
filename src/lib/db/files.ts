// Lưu nội dung file trên đĩa NAS (spec 003). Quyền do PostgREST + RLS storage.objects quyết định trước khi gọi tới đây.
import "server-only";
import { createReadStream } from "node:fs";
import { mkdir, stat, unlink, writeFile } from "node:fs/promises";
import path from "node:path";

export const filesRoot = () => path.resolve(process.env.FILES_DIR || "/data/files");

/** Đường dẫn tuyệt đối an toàn cho (bucket, name); null nếu tên không hợp lệ hoặc thoát khỏi thư mục gốc. */
export function safeFilePath(bucket: string, name: string, root = filesRoot()): string | null {
  if (!/^[a-z0-9][a-z0-9_-]{0,62}$/.test(bucket)) return null;
  if (!name || name.length > 500 || name.startsWith("/") || name.includes("\\") || name.includes("\0")) return null;
  if (name.split("/").some((seg) => seg === "" || seg === "." || seg === "..")) return null;
  const full = path.resolve(root, bucket, name);
  const base = path.resolve(root, bucket) + path.sep;
  return full.startsWith(base) ? full : null;
}

export async function writeObject(full: string, bytes: Uint8Array): Promise<void> {
  await mkdir(path.dirname(full), { recursive: true });
  await writeFile(full, bytes, { flag: "wx" }); // không ghi đè file đã có
}

export async function removeObject(full: string): Promise<void> {
  await unlink(full).catch(() => undefined);
}

export async function openObject(full: string) {
  const st = await stat(full).catch(() => null);
  if (!st?.isFile()) return null;
  return { size: st.size, stream: createReadStream(full) };
}

const MIME: Record<string, string> = {
  pdf: "application/pdf",
  png: "image/png",
  jpg: "image/jpeg",
  jpeg: "image/jpeg",
  gif: "image/gif",
  webp: "image/webp",
  heic: "image/heic",
  zip: "application/zip",
  xlsx: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
  xls: "application/vnd.ms-excel",
  docx: "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
  doc: "application/msword",
  csv: "text/csv; charset=utf-8",
  json: "application/json",
  txt: "text/plain; charset=utf-8",
};

export const mimeOf = (name: string) => MIME[name.split(".").pop()?.toLowerCase() ?? ""] ?? "application/octet-stream";

/** Content-Disposition có tên file tiếng Việt (RFC 5987). */
export function contentDisposition(kind: "inline" | "attachment", fileName: string): string {
  const ascii = fileName.normalize("NFD").replace(/[\u0300-\u036f]/g, "").replace(/đ/g, "d").replace(/Đ/g, "D")
    .replace(/[^\x20-\x7e]/g, "_").replace(/["\\]/g, "_");
  return `${kind}; filename="${ascii}"; filename*=UTF-8''${encodeURIComponent(fileName)}`;
}
