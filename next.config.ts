import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // Mẫu Excel được đọc từ đĩa trong route xuất file, cần đóng gói kèm khi deploy
  outputFileTracingIncludes: { "/api/**": ["./templates/excel/**", "./templates/word/**", "./assets/**"] },
  // pdfmake/pdfkit đọc font từ đĩa, không đóng gói qua webpack
  serverExternalPackages: ["pdfmake"],
};

export default nextConfig;
