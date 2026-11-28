import { describe, expect, it } from "vitest";
import { importable, mergeSources, transform, type CompanyCfg, type SnapRow } from "../../scripts/legacy/transform";

const COMPANIES: CompanyCfg[] = [
  { code: "TV", suffix: "TV", aliases: ["BĐTV"] },
  { code: "VD", suffix: "BĐVĐ", aliases: ["VD"] },
  { code: "MT", suffix: "BĐMT", aliases: ["MT"] },
];
const MAP = { _note: "x" as unknown as string[], "Power House": ["Nhà Power House"], "Chưa phân loại": [""] };
const snap: SnapRow[] = [
  ["rec1", "127/ TV", "2026-10-01", "Thép", "Nhà  power house", "TV", "2026-10-03", "2026-10-04"],
  ["rec2", "04A/TV", "2026-03-28", "Container, thép hộp", "", "TV", "2026-03-30", ""],
  ["rec3", "03/BĐMT", "2026-06-18", "Thép, đinh", "Lạ", "MT", "", ""],
  ["rec4", "03/BĐMT", "2026-06-25", "Dây điện", "Power House", "MT", "", ""],
  ["rec5", "x", "2026-06-25", "Dây điện", "Power House", "MT", "", ""],
];

describe("legacy transform", () => {
  it("áp dụng sửa/xoá/thêm từ web", () => {
    const m = mergeSources(snap.slice(0, 2), {
      rec1: { edit: { hm: "Power House" } },
      rec2: { del: true },
      web1: { added: true, so: "128/TV", ngay: "2026-10-20", vt: "Ống", hm: "", cty: "TV", dk: "", giao: "" },
    });
    expect(m.map((r) => [r.id, r.hm, r.source])).toEqual([["rec1", "Power House", "lark"], ["web1", "", "web"]]);
  });

  it("chuẩn hoá số, hạng mục, trạng thái, loại phiếu, trùng số", () => {
    const [a, b, c, d, e] = transform(snap, {}, MAP, COMPANIES);
    expect(a).toMatchObject({ requestNo: "127/TV", seq: 127, variant: "", workItem: "Power House", status: "delivered", formType: "steel", issues: [] });
    expect(b).toMatchObject({ requestNo: "4A/TV", variant: "A", workItem: "Chưa phân loại", status: "approved", formType: "other" });
    expect(c.issues[0]).toMatch(/chưa có trong bảng ghép/);
    expect(c.formType).toBe("other");
    expect(d).toMatchObject({ requestNo: "3/BĐMT", variant: "~2" });
    expect(d.issues[0]).toMatch(/Trùng số/);
    expect(importable(e)).toBe(false);
  });
});
