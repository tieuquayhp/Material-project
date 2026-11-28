import { describe, expect, it } from "vitest";
import ExcelJS from "exceljs";
import { buildMatcher, similarity } from "@/lib/domain/material-match";
import { buildImportTemplate, parseImportFile } from "@/lib/excel/request-import";

const mats = [
  { id: "m1", code: "XM01", name: "Xi măng PCB40", unit: "Tấn", aliases: ["Xi mang Ha Tien"] },
  { id: "m2", code: null, name: "Cát vàng", unit: "m3" },
  {
    id: "m3",
    code: "D16",
    name: "Thép D16 CB400",
    unit: "Cây",
    is_steel: true,
    steel_length_m: 11.7,
    steel_unit_weight: 1.58,
  },
  { id: "m4", code: null, name: "Dây điện CV 2.5mm2", unit: "Mét" },
];

describe("đối chiếu tên vật tư", () => {
  const match = buildMatcher(mats);
  it("khớp theo mã, tên, tên gọi khác và khi bỏ dấu", () => {
    expect(match("XM01", "abc").how).toBe("code");
    expect(match("", "  cát   vàng ").material?.id).toBe("m2");
    expect(match("", "Xi mang Ha Tien").how).toBe("alias");
    expect(match("", "CAT VANG").material?.id).toBe("m2");
    expect(match("", "xi mang pcb40").how).toBe("loose");
  });
  it("gợi ý tên gần giống khi chưa khớp", () => {
    const r = match("", "Dây điện CV2.5");
    expect(r.material).toBeNull();
    expect(r.suggestions[0]?.id).toBe("m4");
    expect(match("", "Máy bơm nước").suggestions).toEqual([]);
  });
  it("độ giống nằm trong 0..1", () => {
    expect(similarity("Cát vàng", "Cát vàng")).toBeCloseTo(1);
    expect(similarity("abc", "xyz")).toBe(0);
  });
});

async function fill(buf: Buffer, rows: (string | number | Date | null)[][]) {
  const wb = new ExcelJS.Workbook();
  await wb.xlsx.load(buf as unknown as ArrayBuffer);
  const ws = wb.getWorksheet("Nhập vật tư")!;
  rows.forEach((r, i) =>
    r.forEach((v, j) => v != null && (ws.getRow(5 + i).getCell(j + 1).value = v)),
  );
  return wb.xlsx.writeBuffer();
}

describe("file mẫu nhập vật tư", () => {
  it("tạo mẫu có danh sách chọn tên và đọc lại được", async () => {
    const buf = await buildImportTemplate("other", mats);
    const wb = new ExcelJS.Workbook();
    await wb.xlsx.load(buf as unknown as ArrayBuffer);
    expect(wb.getWorksheet("Danh mục")!.rowCount).toBe(mats.length + 1);
    expect(wb.getWorksheet("Nhập vật tư")!.getCell("C5").dataValidation?.type).toBe("list");

    // cột: STT, Mã, Tên, ĐVT, Số lượng, Quy cách, Mục đích, Ngày
    const filled = await fill(buf, [
      [null, null, "Cát vàng", null, 12.5, "loại 1", "Đổ bê tông", "05/12/2026"],
      [null, null, "Day dien CV 2.5mm2", "Mét", "1.200", null, null, null],
      [null, null, "Máy bơm nước", "Cái", 2],
      [null, null, "Xi măng PCB40", null, null],
    ]);
    const res = await parseImportFile(filled as ArrayBuffer, "other", mats);
    expect(res.fileType).toBe("other");
    expect(res.rows).toHaveLength(4);
    const [a, b, c, d] = res.rows;
    expect(a).toMatchObject({
      materialId: "m2",
      unit: "m3",
      qty: 12.5,
      neededDate: "2026-12-05",
      purpose: "Đổ bê tông",
    });
    expect(b).toMatchObject({ materialId: "m4", how: "loose", qty: 1200 });
    expect(c.materialId).toBeNull();
    expect(d.problems).toContain("Thiếu số lượng");
  });

  it("mẫu thép chỉ có vật tư thép và lấy quy cách theo danh mục", async () => {
    const buf = await buildImportTemplate("steel", mats);
    const filled = await fill(buf, [[null, null, "Thép D16 CB400", 30]]);
    const res = await parseImportFile(filled as ArrayBuffer, "steel", mats);
    expect(res.rows[0]).toMatchObject({
      materialId: "m3",
      qty: 30,
      barLengthM: 11.7,
      unitWeight: 1.58,
    });
    const warn = await parseImportFile(filled as ArrayBuffer, "other", mats);
    expect(warn.warning).toBeTruthy();
  });
});
