// Cấu hình hồ sơ đính kèm (FR-010, FR-011). Đổi giới hạn dung lượng hoặc địa chỉ Lark tại đây.
import { vi } from "@/lib/i18n/vi";

export const ATTACHMENT_SLOTS = [
  "pdn",
  "delivery_note",
  "supplier_payment_request",
  "payment_file",
  "debit_file",
] as const;
export type AttachmentSlot = (typeof ATTACHMENT_SLOTS)[number];
export const slotLabel = (s: AttachmentSlot) => vi.attachmentSlot[s];

/** Giới hạn mỗi file; bucket Storage cũng đặt 20 MB */
export const MAX_FILE_MB = 20;
export const ACCEPT = "application/pdf,image/*,.xlsx,.xls,.docx,.doc";

// File cũ trên Lark Base: tải bằng phiên đăng nhập Lark của người xem
const LARK_HOST = "https://bdanmndlongphu1.jp.larksuite.com";
const LARK_TABLE = `${LARK_HOST}/wiki/ZWlJwsxo6ie0uJkt8ufjrDZ1pre?table=tblH2p7etZmSXNv9&view=vewqEu3gcc`;
export const larkDownloadUrl = (token: string) =>
  `${LARK_HOST}/space/api/box/stream/download/all/${encodeURIComponent(token)}/`;
export const larkRecordUrl = (legacyId: string) =>
  `${LARK_TABLE}&record=${encodeURIComponent(legacyId)}`;

export type Attachment = {
  id: string;
  slot: AttachmentSlot;
  file_name: string;
  mime: string;
  size: number;
  storage_path: string | null;
  lark_token: string | null;
  source: "app" | "lark";
  created_at: string;
};
export const ATTACHMENT_COLS =
  "id, slot, file_name, mime, size, storage_path, lark_token, source, created_at";

/** Đường dẫn trong bucket: {request_id}/{ngẫu nhiên}-{tên an toàn}; thư mục đầu là mã phiếu để policy kiểm quyền */
export function storagePath(requestId: string, fileName: string) {
  const dot = fileName.lastIndexOf(".");
  const ext =
    dot > 0
      ? fileName
          .slice(dot)
          .toLowerCase()
          .replace(/[^.a-z0-9]/g, "")
      : "";
  const base =
    (dot > 0 ? fileName.slice(0, dot) : fileName)
      .normalize("NFD")
      .replace(/[̀-ͯ]/g, "")
      .replace(/đ/g, "d")
      .replace(/Đ/g, "D")
      .replace(/[^A-Za-z0-9_-]+/g, "-")
      .replace(/^-+|-+$/g, "")
      .slice(0, 60) || "file";
  return `${requestId}/${randomHex(8)}-${base}${ext}`;
}

/** crypto.randomUUID chỉ có trên HTTPS/localhost; getRandomValues dùng được cả khi mở qua http trong mạng nội bộ */
function randomHex(len: number) {
  const bytes = crypto.getRandomValues(new Uint8Array(Math.ceil(len / 2)));
  return Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("").slice(0, len);
}

export function mimeOf(name: string, given = "") {
  if (given) return given;
  const e = name.split(".").pop()?.toLowerCase() ?? "";
  return (
    (
      {
        pdf: "application/pdf",
        jpg: "image/jpeg",
        jpeg: "image/jpeg",
        png: "image/png",
        webp: "image/webp",
        heic: "image/heic",
      } as Record<string, string>
    )[e] ?? "application/octet-stream"
  );
}
export const previewable = (mime: string) =>
  mime === "application/pdf" || mime.startsWith("image/");

export function formatSize(b: number) {
  if (!b) return "";
  return b < 1024 * 1024
    ? `${Math.max(1, Math.round(b / 1024))} KB`
    : `${(b / 1024 / 1024).toFixed(1).replace(".", ",")} MB`;
}
