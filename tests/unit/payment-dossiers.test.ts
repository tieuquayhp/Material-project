import { describe, expect, it } from "vitest";
import { dossierStats, dotLabel, dotNumber, filterDossiers, isPdf, type DossierFile, type DossierRow } from "@/lib/payment-dossiers";

const file = (id: string, kind: "payment" | "debt", name: string): DossierFile => ({
  id,
  dossier_id: "x",
  kind,
  file_name: name,
  mime: "application/pdf",
  size: 1000,
  storage_path: `x/${id}.pdf`,
  uploaded_at: "2026-12-01T00:00:00Z",
});
const row = (id: string, supplierName: string, dot: string, files: DossierFile[] = []): DossierRow => ({
  id,
  supplierId: supplierName,
  supplierName,
  dot,
  files,
});

const rows = [
  row("1", "Tâm Hòa Phát", "9", [file("a", "payment", "HSTT dot 9.pdf"), file("b", "debt", "HSBN dot 9.pdf")]),
  row("2", "Tâm Hòa Phát", "Đợt 28", [file("c", "payment", "HSTT dot 28.pdf")]),
  row("3", "Song Thình", "1"),
  row("4", "Tâm Hòa Phát", "30", [file("d", "debt", "HSBN dot 30.pdf")]),
];

describe("hồ sơ thanh toán", () => {
  it("đọc số đợt và hiển thị nhãn đợt", () => {
    expect(dotNumber("Đợt 28")).toBe(28);
    expect(dotNumber("không có số")).toBe(-1);
    expect(dotLabel("30")).toBe("Đợt 30");
    expect(dotLabel("Đợt 28")).toBe("Đợt 28");
    expect(dotLabel("")).toBe("Chưa có đợt");
  });

  it("sắp xếp theo tên nhà cung cấp, đợt mới trước", () => {
    const out = filterDossiers(rows, "all", "").map((r) => r.id);
    expect(out).toEqual(["3", "4", "2", "1"]);
  });

  it("lọc chưa có Hồ sơ thanh toán / báo nợ", () => {
    expect(filterDossiers(rows, "no-payment", "").map((r) => r.id).sort()).toEqual(["3", "4"]);
    expect(filterDossiers(rows, "no-debt", "").map((r) => r.id).sort()).toEqual(["2", "3"]);
  });

  it("tìm không dấu theo nhà cung cấp, đợt và tên file", () => {
    expect(filterDossiers(rows, "all", "tam hoa phat 28").map((r) => r.id)).toEqual(["2"]);
    expect(filterDossiers(rows, "all", "HSBN").map((r) => r.id).sort()).toEqual(["1", "4"]);
    expect(filterDossiers(rows, "all", "song thinh").map((r) => r.id)).toEqual(["3"]);
    expect(filterDossiers(rows, "all", "không có gì")).toEqual([]);
  });

  it("lọc theo nhà cung cấp và kết hợp với bộ lọc khác", () => {
    expect(filterDossiers(rows, "all", "", "Song Thình").map((r) => r.id)).toEqual(["3"]);
    expect(filterDossiers(rows, "no-debt", "", "Tâm Hòa Phát").map((r) => r.id)).toEqual(["2"]);
  });

  it("thống kê số hồ sơ, nhà cung cấp và file", () => {
    expect(dossierStats(rows)).toEqual({ dossiers: 4, suppliers: 2, payment: 2, debt: 2 });
  });

  it("chỉ nhận PDF", () => {
    expect(isPdf({ name: "a.PDF" })).toBe(true);
    expect(isPdf({ name: "a", type: "application/pdf" })).toBe(true);
    expect(isPdf({ name: "a.xlsx", type: "application/vnd.ms-excel" })).toBe(false);
  });
});
