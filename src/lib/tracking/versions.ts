/** Nhận diện loại file tracking và chọn phiên bản mới nhất (research R1, contracts/tracking-import.md §1). */

export type FileKind = "bao_no_TV" | "bao_no_VD" | "bao_no_MT" | "bao_no_BDH" | "lan_cap" | "ncc_info" | "danh_muc" | "ncc_index";

export type Classified = { kind: FileKind; key: string; ncc?: string; version: number };

const RULES: { re: RegExp; kind: (m: RegExpMatchArray) => FileKind; ncc?: number; ver: number }[] = [
  { re: /^tracking_bao_no_(TV|VD|MT|BDH)(_v(\d+))?\.csv$/i, kind: (m) => `bao_no_${m[1].toUpperCase()}` as FileKind, ver: 3 },
  { re: /^tracking_lan_cap_hang_thau_phu(_v(\d+))?\.csv$/i, kind: () => "lan_cap", ver: 2 },
  { re: /^ncc_info_(.+?)(_v(\d+))?\.json$/i, kind: () => "ncc_info", ncc: 1, ver: 3 },
  { re: /^danh_muc_vat_tu_(.+?)(_v(\d+))?\.json$/i, kind: () => "danh_muc", ncc: 1, ver: 3 },
  { re: /^NCC_INDEX\.json$/i, kind: () => "ncc_index", ver: 99 },
];

const IGNORED_DIR = /(^|\/)(_luu_tru|_to_delete|rebuild_[^/]*)(\/|$)/i;

/** Phân loại một đường dẫn (trong file nén hoặc tên file); null = bỏ qua */
export function classify(path: string): Classified | null {
  const norm = path.replace(/\\/g, "/");
  if (IGNORED_DIR.test(norm)) return null;
  const name = norm.split("/").pop() ?? "";
  if (/\.bak_/i.test(name) || /^tracking_luy_ke_/i.test(name)) return null;
  for (const r of RULES) {
    const m = name.match(r.re);
    if (!m) continue;
    const kind = r.kind(m);
    const ncc = r.ncc ? m[r.ncc] : undefined;
    const version = m[r.ver] ? Number(m[r.ver]) : 1;
    return { kind, key: ncc ? `${kind}:${ncc}` : kind, ncc, version };
  }
  return null;
}

/**
 * Chọn file cần đọc: nếu trong danh sách có thư mục "Du lieu luy ke" thì chỉ xét file trong đó,
 * không thì chỉ xét file ở gốc (hoặc chọn rời). Mỗi loại (và mỗi mã NCC) lấy phiên bản lớn nhất.
 */
export function pickLatest(paths: string[]): Map<string, { path: string } & Classified> {
  const norm = paths.map((p) => p.replace(/\\/g, "/"));
  const inData = (p: string) => /(^|\/)du lieu luy ke\//i.test(p);
  const hasData = norm.some(inData);
  const depth = (p: string) => p.split("/").length;
  // không có thư mục "Du lieu luy ke": lấy tầng nông nhất có file tracking (thường là gốc file nén)
  const minDepth = Math.min(...norm.filter((p) => classify(p)).map(depth));
  const scope = norm.filter((p) =>
    hasData ? /(^|\/)du lieu luy ke\/[^/]+$/i.test(p) : depth(p) === minDepth,
  );
  const out = new Map<string, { path: string } & Classified>();
  for (const p of scope) {
    const c = classify(p);
    if (!c) continue;
    const cur = out.get(c.key);
    if (!cur || c.version > cur.version) out.set(c.key, { path: p, ...c });
  }
  return out;
}
