import type { NextConfig } from "next";

// Chính sách nội dung (CSP) ở chế độ chỉ báo cáo: trình duyệt ghi vi phạm vào Console nhưng KHÔNG chặn,
// nên không làm hỏng trang. Next.js cần 'unsafe-inline' cho script nhúng của nó. Khi Console sạch lỗi
// CSP trong vài ngày dùng thật, đổi tên header thành "Content-Security-Policy" để bắt đầu chặn.
const CSP_REPORT_ONLY = [
  "default-src 'self'",
  "script-src 'self' 'unsafe-inline'",
  "style-src 'self' 'unsafe-inline'",
  "img-src 'self' data: blob:",
  "font-src 'self' data:",
  "connect-src 'self'",
  "frame-src 'self' blob:",
  "object-src 'self' blob:",
  "worker-src 'self' blob:",
  "frame-ancestors 'self'",
  "base-uri 'self'",
  "form-action 'self'",
].join("; ");

// Các header này chặn thật ngay: không làm đổi cách hiển thị.
// HSTS không kèm includeSubDomains vì bdccgroup.com còn các tên miền phụ khác.
const SECURITY_HEADERS = [
  { key: "Strict-Transport-Security", value: "max-age=31536000" },
  { key: "X-Content-Type-Options", value: "nosniff" },
  { key: "X-Frame-Options", value: "SAMEORIGIN" }, // file PDF của chính app được nhúng khung
  { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" },
  { key: "Permissions-Policy", value: "camera=(), microphone=(), geolocation=()" },
  { key: "Content-Security-Policy-Report-Only", value: CSP_REPORT_ONLY },
];

const nextConfig: NextConfig = {
  poweredByHeader: false, // không lộ "x-powered-by: Next.js"
  async headers() {
    return [{ source: "/:path*", headers: SECURITY_HEADERS }];
  },
  // Mẫu Excel được đọc từ đĩa trong route xuất file, cần đóng gói kèm khi deploy
  outputFileTracingIncludes: { "/api/**": ["./templates/excel/**", "./templates/word/**", "./assets/**"] },
  // pdfmake/pdfkit đọc font từ đĩa, không đóng gói qua webpack
  serverExternalPackages: ["pdfmake"],
  // xem trước nạp tracking gửi payload JSON vài MB (file gốc tải thẳng lên Storage)
  experimental: { serverActions: { bodySizeLimit: "5mb" } },
};

export default nextConfig;
