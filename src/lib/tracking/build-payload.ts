import JSZip from "jszip";
import { fold } from "@/lib/domain/material-match";
import { csvRecords } from "./csv";
import { classify, pickLatest } from "./versions";
import {
  COLUMNS,
  COMPANIES,
  TrackingFileError,
  type CompanyCode,
  type DebitLine,
  type SupplyEvent,
  type TrackingPayload,
  type TrackingWarning,
} from "./types";

/** Một file nguồn: đường dẫn (trong file nén hoặc tên file) và cách đọc nội dung */
export type SourceEntry = { path: string; text: () => Promise<string> };

/** Số dạng "1234.5" (dấu chấm thập phân); trống = 0; không đọc được → null */
export function parseNum(s: string | undefined): number | null {
  const t = (s ?? "").trim().replace(/\s/g, "");
  if (t === "") return 0;
  const n = Number(t);
  return Number.isFinite(n) ? n : null;
}

/** dd/mm/yyyy hoặc yyyy-mm-dd → yyyy-mm-dd; trống/không hợp lệ → null. Có nhiều ngày ("a; b") lấy ngày đầu. */
export function parseDate(s: string | undefined): string | null {
  const t = (s ?? "").split(";")[0].trim();
  let m = t.match(/^(\d{1,2})\/(\d{1,2})\/(\d{4})$/);
  let y: number, mo: number, d: number;
  if (m) [d, mo, y] = [Number(m[1]), Number(m[2]), Number(m[3])];
  else if ((m = t.match(/^(\d{4})-(\d{2})-(\d{2})/))) [y, mo, d] = [Number(m[1]), Number(m[2]), Number(m[3])];
  else return null;
  const dt = new Date(Date.UTC(y, mo - 1, d));
  if (dt.getUTCFullYear() !== y || dt.getUTCMonth() !== mo - 1 || dt.getUTCDate() !== d) return null;
  return `${y}-${String(mo).padStart(2, "0")}-${String(d).padStart(2, "0")}`;
}

const parseIntOrNull = (s: string | undefined) => {
  const t = (s ?? "").trim();
  return /^-?\d+$/.test(t) ? Number(t) : null;
};

/** "VĐ", "vd", "Viễn Đông" → VD */
function companyOf(s: string): CompanyCode | null {
  const f = fold(s).replace(/\s/g, "");
  if (f === "tv" || f.startsWith("tuvan")) return "TV";
  if (f === "vd" || f.startsWith("viendong")) return "VD";
  if (f === "mt" || f.startsWith("mientrung")) return "MT";
  if (f === "bdh" || f.startsWith("bandieuhanh")) return "BDH";
  return null;
}

const baseName = (p: string) => p.replace(/\\/g, "/").split("/").pop() ?? p;

function checkColumns(file: string, header: string[], required: readonly string[]) {
  const missing = required.filter((c) => !header.includes(c));
  if (missing.length) throw new TrackingFileError("TRACKING_BAD_COLUMNS", `${file}: thiếu cột ${missing.join(", ")}`);
}

function readDebitLines(file: string, company: CompanyCode, text: string, warnings: TrackingWarning[]): DebitLine[] {
  const { header, records } = csvRecords(text);
  checkColumns(file, header, COLUMNS.bao_no.required);
  const seen = new Map<string, number>();
  const out: DebitLine[] = [];
  records.forEach((r, i) => {
    const row = i + 2; // dòng trong file, tính cả tiêu đề
    const round = parseIntOrNull(r.so_dot);
    if (!r.ma_ncc || !r.ten_vat_tu || round == null) {
      warnings.push({ file, row, code: "skipped_row", message: "Thiếu đợt, mã NCC hoặc tên vật tư, bỏ qua dòng" });
      return;
    }
    const nums = [r.khoiluong_ky_nay, r.khoiluong_luy_ke, r.gia_tri_ky_nay, r.gia_tri_luy_ke].map(parseNum);
    if (nums.some((n) => n == null))
      warnings.push({ file, row, code: "bad_number", message: "Có ô số không đọc được, tạm tính là 0" });
    const itemName = r.ten_vat_tu.replace(/\s+/g, " ").trim();
    const key = `${round}|${r.ma_ncc}|${fold(itemName)}`;
    const occurrence = (seen.get(key) ?? 0) + 1;
    seen.set(key, occurrence);
    const docDate = parseDate(r.ngay_lap_ho_so);
    if (!docDate)
      warnings.push({
        file,
        row,
        code: "empty_date",
        message: `Đợt ${round} ${r.ma_ncc}: ngày lập hồ sơ trống, dùng ngày lớn nhất của đợt`,
      });
    out.push({
      company,
      round,
      maNcc: r.ma_ncc,
      tenNcc: r.ten_ncc ?? "",
      itemName,
      occurrence,
      docDate,
      qtyPeriod: nums[0] ?? 0,
      qtyCum: nums[1] ?? 0,
      amountPeriod: nums[2] ?? 0,
      amountCum: nums[3] ?? 0,
      sourceRow: row,
    });
  });
  return out;
}

function readSupplyEvents(file: string, text: string, warnings: TrackingWarning[]): SupplyEvent[] {
  const { header, records } = csvRecords(text);
  checkColumns(file, header, COLUMNS.lan_cap.required);
  const out: SupplyEvent[] = [];
  records.forEach((r, i) => {
    const row = i + 2;
    const company = companyOf(r.thau_phu ?? "");
    const seqCum = parseIntOrNull(r.lan_cap_hang_luy_ke);
    if (!r.ma_ncc || !company || seqCum == null) {
      warnings.push({ file, row, code: "skipped_row", message: "Thiếu mã NCC, thầu phụ hoặc lần cấp lũy kế, bỏ qua dòng" });
      return;
    }
    out.push({
      company,
      maNcc: r.ma_ncc,
      tenNcc: r.ten_ncc ?? "",
      seqCum,
      round: parseIntOrNull(r.so_dot),
      seqInRound: parseIntOrNull(r.so_lan_cap_trong_dot),
      requestNo: r.so_pdn ?? "",
      requestDate: parseDate(r.ngay_pdn),
      note: r.ghi_chu ?? "",
      sourceRow: row,
    });
  });
  // N phải nối tiếp 1, 2, 3… trong từng (thầu phụ, NCC)
  const groups = new Map<string, SupplyEvent[]>();
  for (const e of out) groups.set(`${e.company}|${e.maNcc}`, [...(groups.get(`${e.company}|${e.maNcc}`) ?? []), e]);
  for (const [k, list] of groups) {
    const ns = list.map((e) => e.seqCum).sort((a, b) => a - b);
    const gap = ns.some((n, j) => n !== j + 1);
    if (gap)
      warnings.push({
        file,
        code: "seq_gap",
        message: `${k.replace("|", " – ")}: lần cấp không nối tiếp (${ns.join(", ")})`,
      });
  }
  return out;
}

type Json = Record<string, unknown>;
const str = (v: unknown) => (typeof v === "string" && v.trim() ? v.trim() : null);

function readNccInfo(file: string, ncc: string, text: string) {
  const j = JSON.parse(text) as Json;
  const rep = (j.dai_dien ?? {}) as Json;
  const hd = (j.hop_dong ?? {}) as Json;
  const repName = str(rep.ho_ten);
  return {
    maNcc: ncc,
    file,
    fullName: str(j.ten_day_du),
    address: str(j.dia_chi),
    taxCode: str(j.mst),
    representative: repName ? (str(rep.chuc_vu) ? `${repName} – ${str(rep.chuc_vu)}` : repName) : null,
    contractNo: str(hd.so),
    contractSignedDate: parseDate(str(hd.ngay_ky) ?? ""),
    note: str(j.ghi_chu) ?? str(hd.ghi_chu),
  };
}

function readCatalog(file: string, ncc: string, text: string) {
  const j = JSON.parse(text) as Json;
  const items = Array.isArray(j.vat_tu) ? (j.vat_tu as Json[]) : [];
  return items
    .filter((v) => str(v.ten_chuan))
    .map((v) => ({
      maNcc: ncc,
      file,
      standardName: str(v.ten_chuan)!,
      unit: str(v.dvt) ?? "",
      aliases: Array.isArray(v.alias) ? (v.alias as unknown[]).map(str).filter((a): a is string => !!a) : [],
    }));
}

/** Đọc các file nguồn đã chọn thành payload gửi server */
export async function buildPayload(entries: SourceEntry[], fileName: string): Promise<TrackingPayload> {
  const picked = pickLatest(entries.map((e) => e.path));
  const byPath = new Map(entries.map((e) => [e.path.replace(/\\/g, "/"), e]));
  const warnings: TrackingWarning[] = [];
  const versions: Record<string, string> = {};
  const payload: TrackingPayload = {
    fileName,
    storagePath: null,
    versions,
    debitLines: [],
    supplyEvents: [],
    nccInfo: [],
    catalog: [],
    warnings,
  };
  if (!COMPANIES.some((c) => picked.has(`bao_no_${c}`)))
    throw new TrackingFileError("TRACKING_NO_FILES", "cần ít nhất một file tracking_bao_no_TV/VD/MT/BDH");

  for (const [key, f] of [...picked].sort(([a], [b]) => a.localeCompare(b))) {
    const name = baseName(f.path);
    const text = await byPath.get(f.path)!.text();
    versions[key] = name;
    if (f.kind.startsWith("bao_no_")) {
      payload.debitLines.push(...readDebitLines(name, f.kind.slice(7) as CompanyCode, text, warnings));
    } else if (f.kind === "lan_cap") {
      payload.supplyEvents.push(...readSupplyEvents(name, text, warnings));
    } else if (f.kind === "ncc_info" || f.kind === "danh_muc") {
      try {
        if (f.kind === "ncc_info") payload.nccInfo.push(readNccInfo(name, f.ncc!, text));
        else payload.catalog.push(...readCatalog(name, f.ncc!, text));
      } catch {
        warnings.push({ file: name, code: "bad_json", message: "File JSON không đọc được, bỏ qua" });
        delete versions[key];
      }
    }
  }
  return payload;
}

/** Danh sách file trong file nén .zip (chỉ các file có thể là tracking) */
export async function entriesFromZip(data: ArrayBuffer | Uint8Array): Promise<SourceEntry[]> {
  const zip = await JSZip.loadAsync(data);
  return Object.values(zip.files)
    .filter((f) => !f.dir && classify(f.name))
    .map((f) => ({ path: f.name, text: () => f.async("string") }));
}

/** Danh sách file chọn rời trên trình duyệt (File có text()) */
export function entriesFromFiles(files: { name: string; text: () => Promise<string> }[]): SourceEntry[] {
  return files.map((f) => ({ path: baseName(f.name), text: () => f.text() }));
}
