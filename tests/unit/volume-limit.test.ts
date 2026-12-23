import { describe, expect, it } from "vitest";
import { toneOf, usedPct, verdictOf, type LimitLine } from "@/lib/volume-limit";

const L = (name: string, had: number, now: number, lim: number): LimitLine => ({ name, unit: "tấn", had, now, lim });
const fmt = (n: number) => String(n);

describe("khối lượng được duyệt", () => {
  it("tính tỉ lệ và tông màu theo ngưỡng 90% và 100%", () => {
    expect(usedPct(L("a", 960, 120, 1200))).toBeCloseTo(90);
    expect(toneOf(89.9)).toBe("");
    expect(toneOf(90)).toBe("w");
    expect(toneOf(100)).toBe("w");
    expect(toneOf(100.1)).toBe("o");
  });
  it("kết luận: vượt, sắp hết, trong mức", () => {
    const over = verdictOf([L("Thép D18", 0, 50, 40), L("Thép D10", 10, 5, 100)], fmt);
    expect(over.tone).toBe("o");
    expect(over.headline).toBe("Thép D18 vượt 10 tấn");
    expect(verdictOf([L("Bê tông", 960, 120, 1200)], fmt).tone).toBe("w");
    expect(verdictOf([L("Cát", 1, 1, 100)], fmt).tone).toBe("");
  });
});
