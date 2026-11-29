// Chuyển tiếp truy vấn trình duyệt → PostgREST (spec 003). Chỉ chuyển các header PostgREST cần,
// bỏ mọi Authorization do trình duyệt gửi và thay bằng phiên trong cookie.
const FORWARD_REQ = ["accept", "content-type", "prefer", "range", "range-unit", "accept-profile", "content-profile"];
const FORWARD_RES = ["content-type", "content-range", "content-location", "location", "preference-applied"];

export function forwardRequestHeaders(src: Headers, token: string | null): Headers {
  const h = new Headers();
  for (const k of FORWARD_REQ) {
    const v = src.get(k);
    if (v) h.set(k, v);
  }
  if (token) h.set("authorization", `Bearer ${token}`);
  return h;
}

export function forwardResponseHeaders(src: Headers): Headers {
  const h = new Headers({ "cache-control": "no-store" });
  for (const k of FORWARD_RES) {
    const v = src.get(k);
    if (v) h.set(k, v);
  }
  return h;
}

/** Đường dẫn PostgREST hợp lệ: tên bảng/view hoặc rpc/<tên hàm>. */
export function restTarget(base: string, segments: string[], search: string): string | null {
  if (segments.length === 0 || segments.length > 2) return null;
  if (!segments.every((s) => /^[A-Za-z0-9_]+$/.test(s))) return null;
  if (segments.length === 2 && segments[0] !== "rpc") return null;
  return `${base.replace(/\/$/, "")}/${segments.join("/")}${search}`;
}
