// Số phiếu: "<số thứ tự>/<ký hiệu công ty>", ví dụ "128/TV", "112/BĐVĐ" (research R4).

export interface CompanyNumbering {
  code: string; // TV | VD | MT
  numberSuffix: string; // TV | BĐVĐ | BĐMT
  numberAliases: string[]; // các ký hiệu cũ cũng thuộc công ty này, vd ["BĐTV", "TV"]
  numberFormat?: string; // mặc định "{n}/{suffix}"
}

export function formatRequestNo(seq: number, c: CompanyNumbering): string {
  if (!Number.isInteger(seq) || seq < 1) throw new Error("Số thứ tự phiếu phải là số nguyên dương");
  return (c.numberFormat ?? "{n}/{suffix}").replace("{n}", String(seq)).replace("{suffix}", c.numberSuffix);
}

export interface ParsedRequestNo {
  seq: number;
  /** phần chữ sau số, vd "A" trong "04A/TV" */
  variant: string;
  suffix: string;
}

/** Đọc số phiếu gõ tay: "127/ TV", "04A/TV", "111/ BĐVĐ", "PĐN 76- BĐTV" → null nếu không đọc được. */
export function parseRequestNo(raw: string): ParsedRequestNo | null {
  const s = raw.normalize("NFC").replace(/\s+/g, " ").trim();
  const m = /^(?:P[ĐD]N\s*)?(\d+)\s*([A-Za-z]?)\s*[/\-–]\s*([\p{L}]+)$/u.exec(s);
  if (!m) return null;
  return { seq: Number(m[1]), variant: m[2].toUpperCase(), suffix: m[3].toUpperCase() };
}

/** Xác định công ty từ ký hiệu trong số phiếu, dựa vào suffix và alias. */
export function companyFromSuffix(suffix: string, companies: CompanyNumbering[]): CompanyNumbering | null {
  const s = suffix.normalize("NFC").toUpperCase();
  return (
    companies.find(
      (c) =>
        c.numberSuffix.toUpperCase() === s ||
        c.code.toUpperCase() === s ||
        c.numberAliases.some((a) => a.normalize("NFC").toUpperCase() === s),
    ) ?? null
  );
}

/** Chuẩn hoá số phiếu cũ về dạng chuẩn của công ty; giữ hậu tố biến thể ("04A/TV"). */
export function normalizeRequestNo(raw: string, companies: CompanyNumbering[]): string | null {
  const p = parseRequestNo(raw);
  if (!p) return null;
  const c = companyFromSuffix(p.suffix, companies);
  if (!c) return null;
  const base = formatRequestNo(p.seq, c);
  return p.variant ? base.replace(String(p.seq), `${p.seq}${p.variant}`) : base;
}
