import { NextResponse, type NextRequest } from "next/server";
import { SESSION_COOKIE, sessionCookieOptions, shouldRefresh, signSession, verifySession } from "@/lib/db/session";

// Kiểm tra phiên đăng nhập (spec 003): chưa đăng nhập → /dang-nhap (API trả 401); phiên sắp hết thì cấp lại.
const PUBLIC = ["/dang-nhap", "/api/auth/login", "/api/storage/object"];

export async function middleware(req: NextRequest) {
  const { pathname } = req.nextUrl;
  if (PUBLIC.some((p) => pathname === p || pathname.startsWith(p + "/"))) return NextResponse.next();
  if (!process.env.JWT_SECRET) return NextResponse.next(); // chưa cấu hình: trang sẽ báo lỗi cấu hình

  const s = await verifySession(req.cookies.get(SESSION_COOKIE)?.value);
  if (!s) {
    if (pathname.startsWith("/api/"))
      return NextResponse.json({ code: "NOT_ALLOWED", message: "Phiên đăng nhập đã hết, vui lòng đăng nhập lại." }, { status: 401 });
    const to = req.nextUrl.clone();
    to.pathname = "/dang-nhap";
    to.search = "";
    const res = NextResponse.redirect(to);
    res.cookies.delete(SESSION_COOKIE);
    return res;
  }
  const res = NextResponse.next();
  if (shouldRefresh(s)) {
    const secure = req.nextUrl.protocol === "https:" || req.headers.get("x-forwarded-proto") === "https";
    res.cookies.set(SESSION_COOKIE, await signSession({ id: s.id, email: s.email }), sessionCookieOptions(secure));
  }
  return res;
}

export const config = { matcher: ["/((?!_next/static|_next/image|favicon.ico|icon.png|apple-icon.png|logo-bdcc.png|api/health).*)"] };
