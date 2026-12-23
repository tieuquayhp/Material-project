// Khối lượng được duyệt (hợp đồng với CĐT) so với đã cấp + kỳ này: dùng cho thanh tỉ lệ và ô kết luận.
export type LimitLine = { name: string; unit: string; had: number; now: number; lim: number };
export type Tone = "" | "w" | "o";

/** Tỉ lệ (%) khối lượng được duyệt sau kỳ này */
export const usedPct = (l: Pick<LimitLine, "had" | "now" | "lim">) => ((l.had + l.now) / l.lim) * 100;
export const toneOf = (pct: number): Tone => (pct > 100 ? "o" : pct >= 90 ? "w" : "");

/** Kết luận cho cả phiếu: tone + dòng tóm tắt + gợi ý hành động */
export function verdictOf(lines: LimitLine[], fmt: (n: number) => string): { tone: Tone; headline: string; hint: string } {
  const over = lines.filter((l) => usedPct(l) > 100);
  const near = lines.filter((l) => usedPct(l) >= 90 && usedPct(l) <= 100);
  if (over.length)
    return {
      tone: "o",
      headline: over.map((l) => `${l.name} vượt ${fmt(l.had + l.now - l.lim)} ${l.unit}`).join("; "),
      hint: "Giảm số lượng, trả lại, hoặc duyệt kèm lý do.",
    };
  if (near.length)
    return {
      tone: "w",
      headline: near.map((l) => `${l.name} sẽ đạt ${fmt(usedPct(l))}%`).join("; "),
      hint: "Còn trong khối lượng được duyệt nhưng sắp hết.",
    };
  return { tone: "", headline: "Tất cả vật tư còn trong khối lượng được duyệt", hint: "Không có dòng nào cần xem xét thêm." };
}
