import "server-only";
import { storageError, type DbError, type Rest, type StorageApi } from "./core";
import { removeObject, safeFilePath, writeObject } from "./files";
import { signFileToken } from "./session";

const KNOWN = new Set(["NOT_ALLOWED", "INVALID_PATH", "FILE_TOO_LARGE", "DUPLICATE", "BUCKET_NOT_FOUND"]);

function mapRpcError(e: { message?: string; code?: string } | null): DbError {
  if (e?.code === "42501") return storageError("NOT_ALLOWED"); // RLS chặn
  const m = e?.message ?? "";
  return storageError(KNOWN.has(m) ? m : "NOT_ALLOWED");
}

/** Ghi file: kiểm quyền + ghi siêu dữ liệu bằng PostgREST (RLS), rồi ghi nội dung lên đĩa. */
export async function putObject(
  rest: Rest,
  bucket: string,
  name: string,
  bytes: Uint8Array,
  mime: string,
): Promise<{ data: { path: string } | null; error: DbError | null }> {
  const full = safeFilePath(bucket, name);
  if (!full) return { data: null, error: storageError("INVALID_PATH") };
  const { error } = await rest.rpc("storage_object_put", {
    p_bucket: bucket,
    p_name: name,
    p_size: bytes.byteLength,
    p_mime: mime,
  });
  if (error) return { data: null, error: mapRpcError(error) };
  try {
    await writeObject(full, bytes);
  } catch {
    await rest.rpc("storage_object_abort", { p_bucket: bucket, p_name: name });
    await removeObject(full).catch(() => undefined);
    return { data: null, error: storageError("WRITE_FAILED") };
  }
  return { data: { path: name }, error: null };
}

export async function signObjectUrl(
  rest: Rest,
  bucket: string,
  name: string,
  expiresIn: number,
  download?: string | boolean,
): Promise<{ data: { signedUrl: string } | null; error: DbError | null }> {
  if (!safeFilePath(bucket, name)) return { data: null, error: storageError("INVALID_PATH") };
  const { data, error } = await rest.rpc("storage_object_readable", { p_bucket: bucket, p_name: name });
  if (error || data !== true) return { data: null, error: storageError("NOT_FOUND") };
  const dl = download === true ? name.split("/").pop() : typeof download === "string" && download ? download : undefined;
  const t = await signFileToken({ b: bucket, p: name, dl }, expiresIn);
  return { data: { signedUrl: `/api/storage/object?t=${encodeURIComponent(t)}` }, error: null };
}

export function serverStorage(rest: Rest): StorageApi {
  return {
    from: (bucket) => ({
      upload: async (path, body, opts) => {
        const bytes =
          body instanceof Uint8Array ? body : body instanceof ArrayBuffer ? new Uint8Array(body) : new Uint8Array(await body.arrayBuffer());
        return putObject(rest, bucket, path, bytes, opts?.contentType ?? "application/octet-stream");
      },
      createSignedUrl: (path, expiresIn, opts) => signObjectUrl(rest, bucket, path, expiresIn, opts?.download),
    }),
  };
}
