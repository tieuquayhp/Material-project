// Phiên đăng nhập (spec 003): JWT HS256 trong cookie httpOnly. PostgREST xác thực cùng khoá JWT_SECRET
// và chuyển sang role `authenticated`; auth.uid() đọc `sub`. Dùng được cả ở middleware (edge) lẫn server.
import { SignJWT, jwtVerify, type JWTPayload } from "jose";

export const SESSION_COOKIE = "mp_session";
export const SESSION_DAYS = 7;
const FILE_TOKEN_SALT = ":files"; // khoá riêng cho liên kết tải file, để token file không dùng được với PostgREST

export type SessionUser = { id: string; email: string };

function secretBytes(suffix = ""): Uint8Array {
  const s = process.env.JWT_SECRET ?? "";
  if (s.length < 32) throw new Error("JWT_SECRET chưa cấu hình hoặc ngắn hơn 32 ký tự");
  return new TextEncoder().encode(s + suffix);
}

export async function signSession(u: SessionUser, days = SESSION_DAYS): Promise<string> {
  return new SignJWT({ email: u.email, role: "authenticated", aud: "authenticated" })
    .setProtectedHeader({ alg: "HS256", typ: "JWT" })
    .setSubject(u.id)
    .setIssuedAt()
    .setExpirationTime(`${days}d`)
    .sign(secretBytes());
}

export type Session = SessionUser & { exp: number };

export async function verifySession(token: string | undefined | null): Promise<Session | null> {
  if (!token) return null;
  try {
    const { payload } = await jwtVerify(token, secretBytes(), { algorithms: ["HS256"], audience: "authenticated" });
    if (payload.role !== "authenticated" || typeof payload.sub !== "string" || !payload.exp) return null;
    return { id: payload.sub, email: typeof payload.email === "string" ? payload.email : "", exp: payload.exp };
  } catch {
    return null;
  }
}

/** Còn dưới một nửa thời hạn thì cấp lại cookie (phiên trượt). */
export function shouldRefresh(s: Session, nowSec = Math.floor(Date.now() / 1000)): boolean {
  return s.exp - nowSec < (SESSION_DAYS * 86400) / 2;
}

export const sessionCookieOptions = (secure: boolean) => ({
  httpOnly: true,
  secure,
  sameSite: "lax" as const,
  path: "/",
  maxAge: SESSION_DAYS * 86400,
});

// ===== Liên kết tải file có hạn =====
export type FileClaims = { b: string; p: string; dl?: string };

export async function signFileToken(c: FileClaims, seconds: number): Promise<string> {
  const ttl = Math.min(Math.max(Math.floor(seconds), 30), 86400);
  return new SignJWT({ ...c, typ: "file" } as JWTPayload)
    .setProtectedHeader({ alg: "HS256" })
    .setIssuedAt()
    .setExpirationTime(`${ttl}s`)
    .sign(secretBytes(FILE_TOKEN_SALT));
}

export async function verifyFileToken(t: string | null): Promise<FileClaims | null> {
  if (!t) return null;
  try {
    const { payload } = await jwtVerify(t, secretBytes(FILE_TOKEN_SALT), { algorithms: ["HS256"] });
    if (payload.typ !== "file" || typeof payload.b !== "string" || typeof payload.p !== "string") return null;
    return { b: payload.b, p: payload.p, dl: typeof payload.dl === "string" ? payload.dl : undefined };
  } catch {
    return null;
  }
}
