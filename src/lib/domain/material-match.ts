// Đối chiếu tên vật tư trong file người dùng nhập với danh mục vật tư.
// Thứ tự: mã vật tư → tên đúng → tên gọi khác → tên bỏ dấu/khoảng trắng → gợi ý gần giống.

export type CatalogMaterial = {
  id: string;
  code: string | null;
  name: string;
  unit: string;
  aliases?: string[];
  is_steel?: boolean;
  steel_length_m?: number | null;
  steel_unit_weight?: number | null;
};

export type MatchHow = "code" | "name" | "alias" | "loose";
export type MatchResult = {
  material: CatalogMaterial | null;
  how: MatchHow | null;
  /** gợi ý khi chưa khớp, tốt nhất trước */
  suggestions: CatalogMaterial[];
};

/** bỏ dấu, chữ thường, gộp khoảng trắng, bỏ ký tự phân cách */
export const fold = (s: string) =>
  s
    .normalize("NFD")
    .replace(/[̀-ͯ]/g, "")
    .replace(/[đĐ]/g, "d")
    .toLowerCase()
    .replace(/[^a-z0-9.,/x×*%]+/g, " ")
    .replace(/×/g, "x")
    .trim()
    .replace(/\s+/g, " ");
const exact = (s: string) => s.trim().replace(/\s+/g, " ").toLowerCase();
const tokens = (s: string) => new Set(fold(s).split(" ").filter(Boolean));
const bigrams = (s: string) => {
  const t = fold(s).replace(/ /g, "");
  const out = new Map<string, number>();
  for (let i = 0; i < t.length - 1; i++)
    out.set(t.slice(i, i + 2), (out.get(t.slice(i, i + 2)) ?? 0) + 1);
  return out;
};

/** độ giống 0..1: trung bình hệ số Dice trên cặp ký tự và tỉ lệ từ trùng */
export function similarity(a: string, b: string) {
  const ba = bigrams(a);
  const bb = bigrams(b);
  let inter = 0;
  let na = 0;
  let nb = 0;
  ba.forEach((n, k) => {
    na += n;
    inter += Math.min(n, bb.get(k) ?? 0);
  });
  bb.forEach((n) => (nb += n));
  const dice = na + nb ? (2 * inter) / (na + nb) : 0;
  const ta = tokens(a);
  const tb = tokens(b);
  let common = 0;
  ta.forEach((t) => tb.has(t) && common++);
  const jac = ta.size + tb.size ? common / (ta.size + tb.size - common) : 0;
  return (dice + jac) / 2;
}

export function buildMatcher(list: CatalogMaterial[]) {
  const byCode = new Map<string, CatalogMaterial>();
  const byName = new Map<string, CatalogMaterial>();
  const byAlias = new Map<string, CatalogMaterial>();
  const byFold = new Map<string, CatalogMaterial>();
  for (const m of list) {
    if (m.code) byCode.set(exact(m.code), m);
    byName.set(exact(m.name), m);
    for (const a of m.aliases ?? []) if (!byAlias.has(exact(a))) byAlias.set(exact(a), m);
    for (const t of [m.name, ...(m.aliases ?? [])])
      if (!byFold.has(fold(t))) byFold.set(fold(t), m);
  }
  return (code: string, name: string, limit = 3): MatchResult => {
    const c = exact(code);
    const n = exact(name);
    const hit = (material: CatalogMaterial, how: MatchHow): MatchResult => ({
      material,
      how,
      suggestions: [],
    });
    if (c && byCode.has(c)) return hit(byCode.get(c)!, "code");
    if (n && byName.has(n)) return hit(byName.get(n)!, "name");
    if (n && byAlias.has(n)) return hit(byAlias.get(n)!, "alias");
    if (n && byFold.has(fold(n))) return hit(byFold.get(fold(n))!, "loose");
    if (!n) return { material: null, how: null, suggestions: [] };
    const scored = list
      .map((m) => ({
        m,
        s: Math.max(similarity(n, m.name), ...(m.aliases ?? []).map((a) => similarity(n, a))),
      }))
      .filter((x) => x.s >= 0.35)
      .sort((a, b) => b.s - a.s)
      .slice(0, limit);
    return { material: null, how: null, suggestions: scored.map((x) => x.m) };
  };
}
