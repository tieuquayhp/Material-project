// Chuyển phiếu cũ (ảnh chụp Lark + phiếu thêm trên web artifact) sang dạng nhập vào bảng requests (research R6).
import { parseRequestNo } from "../../src/lib/domain/numbering";

/** [legacy_id, số phiếu, ngày đề nghị, vật tư, hạng mục, công ty, ngày dự kiến, ngày giao] */
export type SnapRow = [string, string, string, string, string, string, string, string];
export interface WebRecord {
  added?: boolean; del?: boolean;
  edit?: Partial<Record<"so" | "ngay" | "vt" | "hm" | "cty" | "dk" | "giao", string>>;
  so?: string; ngay?: string; vt?: string; hm?: string; cty?: string; dk?: string; giao?: string;
}
export type HangMucMap = Record<string, string[]>;

export interface CompanyCfg { code: string; suffix: string; aliases: string[] }

export interface LegacyRequest {
  legacyId: string;
  legacyNo: string;
  companyCode: string;
  seq: number;
  variant: string;
  requestNo: string;
  requestDate: string;
  formType: "steel" | "other";
  workItem: string;
  originalWorkItem: string;
  materialText: string;
  expectedDate: string | null;
  deliveredDate: string | null;
  status: "approved" | "delivered";
  source: "lark" | "web";
  issues: string[];
}

const key = (s: string) => s.normalize("NFC").replace(/\s+/g, " ").trim().toLowerCase();
const isoDate = (s: string | undefined) => (s && /^\d{4}-\d{2}-\d{2}$/.test(s.trim()) ? s.trim() : null);

export function workItemIndex(map: HangMucMap) {
  const idx = new Map<string, string>();
  for (const [canon, aliases] of Object.entries(map)) {
    if (canon.startsWith("_")) continue;
    idx.set(key(canon), canon);
    for (const a of aliases) idx.set(key(a), canon);
  }
  return idx;
}

/** Gộp ảnh chụp Lark với thay đổi trên web: sửa đè, xoá, thêm mới. */
export function mergeSources(snap: SnapRow[], web: Record<string, WebRecord>) {
  const out: { id: string; so: string; ngay: string; vt: string; hm: string; cty: string; dk: string; giao: string; source: "lark" | "web" }[] = [];
  for (const r of snap) {
    const o = web[r[0]] ?? {};
    if (o.del === true) continue;
    const e = o.edit ?? {};
    out.push({
      id: r[0], so: e.so ?? r[1], ngay: e.ngay ?? r[2], vt: e.vt ?? r[3], hm: e.hm ?? r[4],
      cty: e.cty ?? r[5], dk: e.dk ?? r[6], giao: e.giao ?? r[7], source: "lark",
    });
  }
  for (const [id, o] of Object.entries(web)) {
    if (o.added !== true || o.del === true) continue;
    out.push({ id, so: o.so ?? "", ngay: o.ngay ?? "", vt: o.vt ?? "", hm: o.hm ?? "", cty: o.cty || "TV", dk: o.dk ?? "", giao: o.giao ?? "", source: "web" });
  }
  return out;
}

const STEEL_ONLY = /^thép(\s[^,;+]*)?$/i;

export function transform(snap: SnapRow[], web: Record<string, WebRecord>, map: HangMucMap, companies: CompanyCfg[]): LegacyRequest[] {
  const idx = workItemIndex(map);
  const fallback = idx.get(key("Chưa phân loại")) ?? "Chưa phân loại";
  const used = new Map<string, number>();
  const result: LegacyRequest[] = [];

  for (const r of mergeSources(snap, web)) {
    const issues: string[] = [];
    const company = companies.find((c) => c.code === r.cty);
    if (!company) {
      issues.push(`Công ty "${r.cty}" không có trong danh mục, bỏ qua`);
      result.push({ ...emptyRow(r), issues });
      continue;
    }
    const p = parseRequestNo(r.so);
    if (!p) issues.push(`Số phiếu "${r.so}" không đọc được, bỏ qua`);
    else {
      const sfx = p.suffix.normalize("NFC");
      const own = [company.suffix, company.code, ...company.aliases].map((s) => s.normalize("NFC").toUpperCase());
      if (!own.includes(sfx)) issues.push(`Ký hiệu "${p.suffix}" trong số phiếu khác công ty ${company.code}, giữ theo công ty`);
    }
    const requestDate = isoDate(r.ngay);
    if (!requestDate) issues.push("Thiếu ngày đề nghị, bỏ qua");

    const wi = idx.get(key(r.hm));
    if (!wi) issues.push(`Hạng mục "${r.hm}" chưa có trong bảng ghép, xếp vào "${fallback}"`);

    let variant = p?.variant ?? "";
    if (p) {
      const k = `${company.code}|${p.seq}|${variant}`;
      const n = (used.get(k) ?? 0) + 1;
      used.set(k, n);
      // trùng số trong dữ liệu cũ: giữ số hiển thị, thêm biến thể ẩn để không vi phạm ràng buộc duy nhất
      if (n > 1) {
        variant = `${variant}~${n}`;
        issues.push(`Trùng số ${r.so} với phiếu khác của cùng công ty (bản thứ ${n})`);
      }
    }
    const delivered = isoDate(r.giao);
    const shownVariant = variant.replace(/~\d+$/, "");
    result.push({
      legacyId: r.id,
      legacyNo: r.so,
      companyCode: company.code,
      seq: p?.seq ?? 0,
      variant,
      requestNo: p ? `${p.seq}${shownVariant}/${company.suffix}` : "",
      requestDate: requestDate ?? "",
      formType: STEEL_ONLY.test(r.vt.trim()) ? "steel" : "other",
      workItem: wi ?? fallback,
      originalWorkItem: r.hm,
      materialText: r.vt.trim(),
      expectedDate: isoDate(r.dk),
      deliveredDate: delivered,
      status: delivered ? "delivered" : "approved",
      source: r.source,
      issues,
    });
  }
  return result;
}

function emptyRow(r: { id: string; so: string; hm: string; vt: string; source: "lark" | "web" }): Omit<LegacyRequest, "issues"> {
  return {
    legacyId: r.id, legacyNo: r.so, companyCode: "", seq: 0, variant: "", requestNo: "", requestDate: "", formType: "other",
    workItem: "", originalWorkItem: r.hm, materialText: r.vt, expectedDate: null, deliveredDate: null, status: "approved", source: r.source,
  };
}

export const importable = (r: LegacyRequest) => r.seq > 0 && !!r.requestDate && !!r.companyCode;
