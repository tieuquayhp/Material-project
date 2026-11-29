// Client dữ liệu phía server (spec 003): PostgREST tự host + phiên trong cookie.
// Giữ tên supabaseServer() để các trang và action cũ không phải sửa.
import "server-only";
import { cookies } from "next/headers";
import { makeDb, restClient, type Db } from "@/lib/db/core";
import { SESSION_COOKIE, verifySession } from "@/lib/db/session";
import { serverStorage } from "@/lib/db/storage-server";

export const restUrl = () => process.env.POSTGREST_URL || "http://rest:3000";

export async function supabaseServer(): Promise<Db> {
  const store = await cookies();
  const token = store.get(SESSION_COOKIE)?.value;
  const s = await verifySession(token);
  const rest = restClient(restUrl(), s && token ? { Authorization: `Bearer ${token}` } : {});
  return makeDb(rest, serverStorage(rest), {
    getUser: async () => ({ data: { user: s ? { id: s.id, email: s.email } : null }, error: null }),
    signOut: async () => {
      try {
        store.delete(SESSION_COOKIE);
      } catch {
        // gọi từ Server Component: không xoá được cookie, bỏ qua
      }
      return { error: null };
    },
  });
}

/** Client không kèm phiên (role anon) — chỉ dùng cho đăng nhập. */
export const anonRest = () => restClient(restUrl(), {});
