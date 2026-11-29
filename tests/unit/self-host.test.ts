import { beforeAll, describe, expect, it } from "vitest";
import { SignJWT } from "jose";
import {
  shouldRefresh,
  signFileToken,
  signSession,
  verifyFileToken,
  verifySession,
} from "@/lib/db/session";
import { contentDisposition, safeFilePath } from "@/lib/db/files";
import { forwardRequestHeaders, forwardResponseHeaders, restTarget } from "@/lib/db/proxy";

const U = { id: "00000000-0000-0000-0000-0000000000a1", email: "a@test" };

beforeAll(() => {
  process.env.JWT_SECRET = "x".repeat(40);
});

describe("phiên đăng nhập", () => {
  it("ký và xác thực", async () => {
    const s = await verifySession(await signSession(U));
    expect(s?.id).toBe(U.id);
    expect(s?.email).toBe(U.email);
  });
  it("từ chối token giả, sai khoá, hết hạn, thiếu role", async () => {
    expect(await verifySession("abc")).toBeNull();
    expect(await verifySession(undefined)).toBeNull();
    const t = await signSession(U);
    process.env.JWT_SECRET = "y".repeat(40);
    expect(await verifySession(t)).toBeNull();
    process.env.JWT_SECRET = "x".repeat(40);
    const key = new TextEncoder().encode("x".repeat(40));
    const expired = await new SignJWT({ role: "authenticated", aud: "authenticated" })
      .setProtectedHeader({ alg: "HS256" }).setSubject(U.id).setExpirationTime(Math.floor(Date.now() / 1000) - 10).sign(key);
    expect(await verifySession(expired)).toBeNull();
    const anon = await new SignJWT({ role: "anon", aud: "authenticated" })
      .setProtectedHeader({ alg: "HS256" }).setSubject(U.id).setExpirationTime("1h").sign(key);
    expect(await verifySession(anon)).toBeNull();
  });
  it("báo lỗi khi khoá quá ngắn", async () => {
    process.env.JWT_SECRET = "short";
    await expect(signSession(U)).rejects.toThrow(/JWT_SECRET/);
    process.env.JWT_SECRET = "x".repeat(40);
  });
  it("phiên trượt: cấp lại khi còn dưới nửa thời hạn", () => {
    const now = 1_000_000;
    expect(shouldRefresh({ ...U, exp: now + 6 * 86400 }, now)).toBe(false);
    expect(shouldRefresh({ ...U, exp: now + 2 * 86400 }, now)).toBe(true);
  });
  it("token tải file không dùng được làm phiên và ngược lại", async () => {
    const f = await signFileToken({ b: "attachments", p: "x/y.pdf", dl: "Hóa đơn.pdf" }, 600);
    expect(await verifyFileToken(f)).toEqual({ b: "attachments", p: "x/y.pdf", dl: "Hóa đơn.pdf" });
    expect(await verifySession(f)).toBeNull();
    expect(await verifyFileToken(await signSession(U))).toBeNull();
  });
});

describe("đường dẫn file", () => {
  const root = "/data/files";
  it("chấp nhận đường dẫn bình thường", () => {
    expect(safeFilePath("attachments", "abc/1700000000-hoa-don.pdf", root)).toBe("/data/files/attachments/abc/1700000000-hoa-don.pdf");
  });
  it.each(["../x", "a/../../x", "/etc/passwd", "a//b", "a/./b", "a\\b", "", "a\0b"])("chặn %s", (n) => {
    expect(safeFilePath("attachments", n, root)).toBeNull();
  });
  it("chặn tên kho lạ", () => {
    expect(safeFilePath("../x", "a", root)).toBeNull();
    expect(safeFilePath("Attachments", "a", root)).toBeNull();
  });
  it("tên file tiếng Việt khi tải", () => {
    const h = contentDisposition("attachment", "Hợp đồng số 1.pdf");
    expect(h).toContain('filename="Hop dong so 1.pdf"');
    expect(h).toContain("filename*=UTF-8''H%E1%BB%A3p%20%C4%91%E1%BB%93ng%20s%E1%BB%91%201.pdf");
  });
});

describe("proxy PostgREST", () => {
  it("bỏ Authorization/cookie của trình duyệt, gắn phiên", () => {
    const src = new Headers({ authorization: "Bearer gia", cookie: "a=b", prefer: "count=exact", accept: "application/json", "x-forwarded-for": "1.2.3.4" });
    const h = forwardRequestHeaders(src, "tok");
    expect(h.get("authorization")).toBe("Bearer tok");
    expect(h.get("cookie")).toBeNull();
    expect(h.get("x-forwarded-for")).toBeNull();
    expect(h.get("prefer")).toBe("count=exact");
    expect(forwardRequestHeaders(src, null).get("authorization")).toBeNull();
  });
  it("chỉ trả các header cần thiết", () => {
    const h = forwardResponseHeaders(new Headers({ "content-range": "0-9/100", "set-cookie": "x=y", server: "postgrest" }));
    expect(h.get("content-range")).toBe("0-9/100");
    expect(h.get("set-cookie")).toBeNull();
    expect(h.get("cache-control")).toBe("no-store");
  });
  it("chỉ cho bảng hoặc rpc/<hàm>", () => {
    expect(restTarget("http://rest:3000", ["requests"], "?select=*")).toBe("http://rest:3000/requests?select=*");
    expect(restTarget("http://rest:3000/", ["rpc", "save_contract"], "")).toBe("http://rest:3000/rpc/save_contract");
    expect(restTarget("http://rest:3000", ["a", "b"], "")).toBeNull();
    expect(restTarget("http://rest:3000", [".."], "")).toBeNull();
    expect(restTarget("http://rest:3000", [], "")).toBeNull();
  });
});

describe("storagePath khi không có crypto.randomUUID (http nội bộ)", () => {
  it("vẫn tạo được đường dẫn", async () => {
    const { storagePath } = await import("@/lib/attachments");
    const orig = crypto.randomUUID;
    // @ts-expect-error mô phỏng trang mở qua http
    crypto.randomUUID = undefined;
    try {
      expect(storagePath("abc", "Hợp đồng số 1.PDF")).toMatch(/^abc\/[0-9a-f]{8}-Hop-dong-so-1\.pdf$/);
    } finally {
      crypto.randomUUID = orig;
    }
  });
});
