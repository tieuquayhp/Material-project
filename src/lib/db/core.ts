// Client dữ liệu dùng chung (spec 003): giữ giao diện quen thuộc from()/rpc()/storage/auth của code cũ,
// nhưng nói chuyện với PostgREST tự host thay cho Supabase.
import { PostgrestClient } from "@supabase/postgrest-js";

export type DbError = { message: string; code?: string };
export type AuthUser = { id: string; email: string };

export type StorageBucketApi = {
  upload(
    path: string,
    body: Blob | ArrayBuffer | Uint8Array,
    opts?: { contentType?: string; upsert?: boolean },
  ): Promise<{ data: { path: string } | null; error: DbError | null }>;
  createSignedUrl(
    path: string,
    expiresIn: number,
    opts?: { download?: string | boolean },
  ): Promise<{ data: { signedUrl: string } | null; error: DbError | null }>;
};

export type StorageApi = { from(bucket: string): StorageBucketApi };

export type AuthApi = {
  getUser(): Promise<{ data: { user: AuthUser | null }; error: DbError | null }>;
  signOut(): Promise<{ error: DbError | null }>;
};

// eslint-disable-next-line @typescript-eslint/no-explicit-any
export type Rest = PostgrestClient<any, any, any>;

export type Db = {
  from: Rest["from"];
  rpc: Rest["rpc"];
  storage: StorageApi;
  auth: AuthApi;
};

export function makeDb(rest: Rest, storage: StorageApi, auth: AuthApi): Db {
  return { from: rest.from.bind(rest), rpc: rest.rpc.bind(rest), storage, auth };
}

export function restClient(url: string, headers: Record<string, string>, fetchImpl?: typeof fetch): Rest {
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  return new PostgrestClient<any, any, any>(url, { headers, fetch: fetchImpl });
}

/** Thông điệp tiếng Việt cho mã lỗi lưu file trả về từ server. */
export const STORAGE_ERRORS: Record<string, string> = {
  NOT_ALLOWED: "Bạn không có quyền với file này.",
  INVALID_PATH: "Tên/đường dẫn file không hợp lệ.",
  FILE_TOO_LARGE: "File vượt quá dung lượng cho phép.",
  DUPLICATE: "File đã tồn tại.",
  BUCKET_NOT_FOUND: "Kho lưu file không tồn tại.",
  NOT_FOUND: "Không tìm thấy file.",
  WRITE_FAILED: "Không ghi được file lên máy chủ.",
};

export const storageError = (code: string): DbError => ({ code, message: STORAGE_ERRORS[code] ?? code });
