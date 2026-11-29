"use client";
// Client dữ liệu phía trình duyệt (spec 003): mọi truy vấn đi qua app (/api/rest → PostgREST),
// phiên nằm trong cookie httpOnly nên trình duyệt không giữ khoá nào.
import { makeDb, restClient, storageError, type Db, type DbError } from "@/lib/db/core";

async function jsonOrError<T>(res: Response): Promise<{ data: T | null; error: DbError | null }> {
  const body = await res.json().catch(() => null);
  if (!res.ok) return { data: null, error: storageError(body?.code ?? (res.status === 401 ? "NOT_ALLOWED" : "NOT_FOUND")) };
  return { data: body as T, error: null };
}

let cached: Db | null = null;

export function supabaseBrowser(): Db {
  if (cached) return cached;
  const origin = window.location.origin;
  const rest = restClient(`${origin}/api/rest`, {}, (input, init) => fetch(input, { ...init, credentials: "same-origin" }));
  cached = makeDb(
    rest,
    {
      from: (bucket) => ({
        upload: async (path, body, opts) => {
          const q = new URLSearchParams({ bucket, path });
          const res = await fetch(`/api/storage/upload?${q}`, {
            method: "POST",
            headers: { "content-type": opts?.contentType ?? "application/octet-stream" },
            body: body as BodyInit,
            credentials: "same-origin",
          });
          return jsonOrError<{ path: string }>(res);
        },
        createSignedUrl: async (path, expiresIn, opts) => {
          const res = await fetch(`/api/storage/sign`, {
            method: "POST",
            headers: { "content-type": "application/json" },
            body: JSON.stringify({ bucket, path, expiresIn, download: opts?.download ?? null }),
            credentials: "same-origin",
          });
          return jsonOrError<{ signedUrl: string }>(res);
        },
      }),
    },
    {
      getUser: async () => {
        const res = await fetch("/api/auth/me", { credentials: "same-origin", cache: "no-store" });
        const body = await res.json().catch(() => null);
        return { data: { user: body?.user ?? null }, error: null };
      },
      signOut: async () => {
        await fetch("/api/auth/logout", { method: "POST", credentials: "same-origin" });
        return { error: null };
      },
    },
  );
  return cached;
}

/** Đăng nhập: trả về thông điệp lỗi tiếng Việt, hoặc null khi thành công. */
export async function signIn(email: string, password: string): Promise<string | null> {
  const res = await fetch("/api/auth/login", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ email, password }),
    credentials: "same-origin",
  });
  if (res.ok) return null;
  const body = await res.json().catch(() => null);
  return body?.message ?? "Không đăng nhập được, vui lòng thử lại.";
}
