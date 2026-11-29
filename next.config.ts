import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // Mẫu Excel được đọc từ đĩa trong route xuất file, cần đóng gói kèm khi deploy
  outputFileTracingIncludes: { "/api/**": ["./templates/excel/**", "./templates/word/**", "./assets/**"] },
  // pdfmake/pdfkit đọc font từ đĩa, không đóng gói qua webpack
  serverExternalPackages: ["pdfmake"],
  // xem trước nạp tracking gửi payload JSON vài MB (file gốc tải thẳng lên Storage)
  experimental: { serverActions: { bodySizeLimit: "5mb" } },
};

export default nextConfig;
