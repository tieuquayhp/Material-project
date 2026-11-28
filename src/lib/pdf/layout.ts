// Cấu hình bố cục phiếu PDF: chữ cố định trên mẫu, đường dẫn font/dấu, khối chữ ký (constitution IV).
import path from "node:path";
export { SIGNATURE_ROWS } from "./signatures";

export const ASSET_DIR = path.join(process.cwd(), "assets");
export const FONT_FILES = {
  normal: path.join(ASSET_DIR, "fonts", "LiberationSerif-Regular.ttf"),
  bold: path.join(ASSET_DIR, "fonts", "LiberationSerif-Bold.ttf"),
  italics: path.join(ASSET_DIR, "fonts", "LiberationSerif-Italic.ttf"),
  bolditalics: path.join(ASSET_DIR, "fonts", "LiberationSerif-BoldItalic.ttf"),
};
export const STAMP_FILE = path.join(ASSET_DIR, "stamp-da-duyet.png");

export const TEXT = {
  nation: "CỘNG HÒA XÃ HỘI CHỦ NGHĨA VIỆT NAM",
  motto: "Độc lập - Tự do - Hạnh phúc",
  titleSteel: "PHIẾU ĐỀ NGHỊ CẤP VẬT TƯ",
  titleOther: "PHIẾU ĐỀ NGHỊ CẤP CÔNG CỤ DỤNG CỤ/ THIẾT BỊ/ VẬT TƯ",
  to: "Kính gửi:",
  toLines: (project: string) => ["- Tổng công ty Xây dựng Bạch Đằng - CTCP;", `- Ban điều hành dự án ${project}`],
  intro: (company: string) =>
    `Căn cứ tình hình thực tế trên công trường, Công ty ${company} kính đề nghị Tổng công ty Xây dựng Bạch Đằng - CTCP cấp công cụ dụng cụ/thiết bị/vật tư theo chi tiết như sau:`,
  closing: "Đề nghị Tổng công ty Xây dựng Bạch Đằng - CTCP cấp hàng đúng thời gian yêu cầu trên để đảm bảo tiến độ chung của dự án.",
  debitSteel: "báo nợ",
  debitOther: "phân bổ",
};

export const MIN_ROWS = 5; // số dòng tối thiểu của bảng (cho giống mẫu in)
