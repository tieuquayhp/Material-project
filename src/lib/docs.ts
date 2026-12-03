// Sổ văn bản đến / đi — cấu hình dùng chung cho trang danh sách, form và thống kê.
export type DocKind = "den" | "di";
export const isKind = (k: string): k is DocKind => k === "den" || k === "di";

export const DOC_CFG = {
  den: {
    label: "Văn bản đến",
    table: "doc_incoming",
    dateCol: "received_date",
    dateLabel: "Ngày đến",
    unitLabel: "Đơn vị phát hành",
    fileFk: "incoming_id",
    cols: "id, no, code, content, received_date, issuer, issued_date",
  },
  di: {
    label: "Văn bản đi",
    table: "doc_outgoing",
    dateCol: "issued_date",
    dateLabel: "Ngày phát hành",
    unitLabel: "Nơi nhận",
    fileFk: "outgoing_id",
    cols: "id, no, code, content, issued_date, recipients",
  },
} as const;

export type DocFile = { id: string; file_name: string; mime: string; size: number; storage_path: string; uploaded_at: string };
export type DocRow = {
  id: string;
  no: number;
  code: string;
  content: string;
  received_date?: string;
  issuer?: string;
  issued_date: string | null;
  recipients?: string[];
};
export const DOC_FILE_BUCKET = "doc-files";
export const DOC_FILE_COLS = "id, file_name, mime, size, storage_path, uploaded_at";

export const docDate = (r: DocRow, k: DocKind) => (k === "den" ? r.received_date : r.issued_date) ?? "";
export const docUnits = (r: DocRow, k: DocKind): string[] => (k === "den" ? (r.issuer ? [r.issuer] : []) : (r.recipients ?? []));

export const fold = (s: string) =>
  s.normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/[đĐ]/g, "d").toLowerCase();

/** Số tiếp theo gợi ý = số lớn nhất đã dùng + 1 */
export const nextDocNo = (rows: { no: number }[]) => rows.reduce((m, r) => Math.max(m, r.no), 0) + 1;
