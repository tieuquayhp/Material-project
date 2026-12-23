// Hồ sơ thanh toán: mỗi hồ sơ = nhà cung cấp + đợt, có hai nhóm file PDF. Cấu hình dùng chung cho trang, form và test.
export const PAYMENT_BUCKET = "payment-files";
/** Giới hạn mỗi file, khớp bucket payment-files */
export const PAYMENT_MAX_MB = 20;

export const FILE_KINDS = [
  { key: "payment", label: "Hồ sơ thanh toán" },
  { key: "debt", label: "Hồ sơ báo nợ" },
] as const;
export type FileKind = (typeof FILE_KINDS)[number]["key"];
export const isFileKind = (k: string): k is FileKind => k === "payment" || k === "debt";
export const kindLabel = (k: FileKind) => FILE_KINDS.find((x) => x.key === k)!.label;

export type DossierFile = {
  id: string;
  dossier_id: string;
  kind: FileKind;
  file_name: string;
  mime: string;
  size: number;
  storage_path: string;
  uploaded_at: string;
};
export type DossierRow = {
  id: string;
  supplierId: string;
  supplierName: string;
  dot: string;
  files: DossierFile[];
};
export type SupplierOption = { id: string; name: string };

export const FILE_COLS = "id, dossier_id, kind, file_name, mime, size, storage_path, uploaded_at";

export const isPdf = (f: { name: string; type?: string }) =>
  f.type === "application/pdf" || f.name.toLowerCase().endsWith(".pdf");

/** Bỏ dấu, hạ chữ thường để tìm không dấu */
export const fold = (s: string) =>
  s.normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/[đĐ]/g, "d").toLowerCase();

/** "Đợt 30" / "30" → 30; không có số → -1 */
export const dotNumber = (dot: string) => {
  const m = /\d+/.exec(dot);
  return m ? Number(m[0]) : -1;
};
/** Hiển thị đợt: thêm chữ "Đợt" nếu người nhập chỉ ghi số */
export const dotLabel = (dot: string) => (dot ? (/^đợt/i.test(dot.trim()) ? dot.trim() : `Đợt ${dot.trim()}`) : "Chưa có đợt");

export const filesOf = (r: DossierRow, kind: FileKind) => r.files.filter((f) => f.kind === kind);

export type DossierFilter = "all" | "no-payment" | "no-debt";

/** Lọc + tìm không dấu (theo nhà cung cấp, đợt, tên file) rồi sắp xếp: tên NCC, đợt mới trước */
export function filterDossiers(rows: DossierRow[], filter: DossierFilter, query: string, supplierId = ""): DossierRow[] {
  const words = fold(query).split(/\s+/).filter(Boolean);
  return rows
    .filter((r) => {
      if (supplierId && r.supplierId !== supplierId) return false;
      if (filter === "no-payment" && filesOf(r, "payment").length) return false;
      if (filter === "no-debt" && filesOf(r, "debt").length) return false;
      if (!words.length) return true;
      const hay = fold([r.supplierName, r.dot, ...r.files.map((f) => f.file_name)].join(" "));
      return words.every((w) => hay.includes(w));
    })
    .sort(
      (a, b) =>
        a.supplierName.localeCompare(b.supplierName, "vi") ||
        dotNumber(b.dot) - dotNumber(a.dot) ||
        b.dot.localeCompare(a.dot, "vi"),
    );
}

export function dossierStats(rows: DossierRow[]) {
  return {
    dossiers: rows.length,
    suppliers: new Set(rows.map((r) => r.supplierId)).size,
    payment: rows.reduce((n, r) => n + filesOf(r, "payment").length, 0),
    debt: rows.reduce((n, r) => n + filesOf(r, "debt").length, 0),
  };
}
