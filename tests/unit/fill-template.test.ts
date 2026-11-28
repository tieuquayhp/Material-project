import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import path from "node:path";
import JSZip from "jszip";
import { fillTemplate, type ExportRequest } from "@/lib/excel/fill-template";
import { parseTemplateMap } from "@/lib/excel/template-map";
import { XlsxPackage } from "@/lib/excel/ooxml/package";
import { Worksheet } from "@/lib/excel/ooxml/sheet";

const dir = path.resolve(__dirname, "../../templates/excel");
const load = (name: string) => {
  const map = parseTemplateMap(JSON.parse(readFileSync(path.join(dir, `${name}.map.json`), "utf8")));
  return { map, bytes: new Uint8Array(readFileSync(path.join(dir, map.file))) };
};

// Các phần được phép thay đổi; mọi phần khác phải giống byte-for-byte mẫu gốc.
const MAY_CHANGE = /^(xl\/worksheets\/sheet\d+\.xml|xl\/workbook\.xml|xl\/_rels\/workbook\.xml\.rels|\[Content_Types\]\.xml|xl\/drawings\/.*|xl\/comments\d*\.xml)$/;

async function untouchedPartsEqual(a: Uint8Array, b: Uint8Array) {
  const [za, zb] = await Promise.all([JSZip.loadAsync(a), JSZip.loadAsync(b)]);
  const diffs: string[] = [];
  for (const name of Object.keys(za.files)) {
    if (name === "xl/calcChain.xml") {
      if (zb.file(name)) diffs.push("calcChain còn");
      continue;
    }
    if (MAY_CHANGE.test(name)) continue;
    const fb = zb.file(name);
    if (!fb) { diffs.push(`thiếu ${name}`); continue; }
    const [x, y] = await Promise.all([za.file(name)!.async("uint8array"), fb.async("uint8array")]);
    if (Buffer.compare(Buffer.from(x), Buffer.from(y)) !== 0) diffs.push(name);
  }
  return diffs;
}

const reqBase = (n: number, steel: boolean): ExportRequest => ({
  requestNo: steel ? "112/BĐVĐ" : "128/TV",
  requestDate: "2026-10-09",
  roundLabel: "Lần 3 - Tháng 10/2026",
  companyName: steel ? "Viễn Đông" : "Tư vấn",
  projectName: "Nhà máy Nhiệt điện Long Phú 1",
  requesterName: "Nguyễn Văn A",
  requesterPosition: "Cán bộ vật tư",
  workItemName: steel ? "Gói thầu T8" : "Early Work",
  deliveryPlace: "Kho công trường",
  receiverName: "Trần Văn B",
  debitCompany: steel ? "Viễn Đông" : "Tư vấn",
  signatures: { chi_huy_truong: "Lê Văn C", requester: "Nguyễn Văn A" },
  lines: Array.from({ length: n }, (_, i) =>
    steel
      ? { name: `Thép D${10 + i * 2}`, qtyRequested: 10 * (i + 1), qtyApproved: 10 * (i + 1), barLengthM: 11.7, unitWeight: 0.617 + i * 0.1, prevPcs: 5, prevKg: 100, specText: i < 3 ? "CB500-V" : "CB400-V", purpose: "Móng nhà PHB", neededDate: "2026-10-12", designQtyT: 2 }
      : { name: `Vật tư ${i + 1}`, unit: "Cái", qtyRequested: i + 1, qtyApproved: i + 1, specText: "Loại A", purpose: "Thi công", neededDate: "2026-10-12" },
  ),
});

async function openOut(out: Uint8Array, sheet: string) {
  return Worksheet.open(await XlsxPackage.load(out), sheet);
}

describe("mẫu Khác", () => {
  const { map, bytes } = load("khac");

  it("5 dòng: ghi đúng ô, xoá dòng thừa, giữ phần khác", async () => {
    const out = await fillTemplate(bytes, map, reqBase(5, false));
    const ws = await openOut(out, map.sheet);
    expect(ws.getValue("B2")).toBe("Số: 128/TV");
    expect(ws.getValue("B16")).toBe("Vật tư 1");
    expect(ws.getValue("A20")).toBe(5);
    expect(ws.getValue("K16")).toBe("12/10/2026");
    expect(ws.getValue("F14")).toBe("Lũy kế đến hết kỳ trước");
    expect(ws.getValue("B21")).toBeNull(); // dòng mẫu cũ đã được xoá
    expect(ws.getValue("A29")).toBe("- Địa điểm giao hàng: Kho công trường");
    expect(ws.getValue("H40")).toBe("Lê Văn C");
    expect(await untouchedPartsEqual(bytes, out)).toEqual([]);
  });

  it("lũy kế: ghi cột F (kỳ trước) và G (đến hết kỳ này)", async () => {
    const req = reqBase(2, false);
    req.lines[0] = { ...req.lines[0], prevQty: 120, cumQty: 130 };
    const ws = await openOut(await fillTemplate(bytes, map, req), map.sheet);
    expect(ws.getValue("F16")).toBe(120);
    expect(ws.getValue("G16")).toBe(130);
    expect(ws.getValue("F17")).toBeNull();
  });

  it("15 dòng: chèn 2 dòng, ô gộp I:J được tạo, chân phiếu dịch xuống", async () => {
    const out = await fillTemplate(bytes, map, reqBase(15, false));
    const ws = await openOut(out, map.sheet);
    expect(ws.getValue("B30")).toBe("Vật tư 15");
    expect(ws.merges()).toEqual(expect.arrayContaining(["I28:J28", "I29:J29", "I30:J30", "A31:K31", "A42:G42", "A45:J45"]));
    expect(ws.getValue("A31")).toBe("- Địa điểm giao hàng: Kho công trường");
    expect(ws.getValue("H42")).toBe("Lê Văn C");
    const wb = await (await JSZip.loadAsync(out)).file("xl/workbook.xml")!.async("string");
    expect(wb).toContain("$A$1:$L$45");
    expect(wb).toContain('fullCalcOnLoad="1"');
    expect(await untouchedPartsEqual(bytes, out)).toEqual([]);
  });
});

describe("mẫu Thép", () => {
  const { map, bytes } = load("thep");

  it("5 dòng: công thức kg & luỹ kế, cột khối, gộp quy cách", async () => {
    const out = await fillTemplate(bytes, map, reqBase(5, true));
    const ws = await openOut(out, map.sheet);
    expect(ws.getValue("A2")).toBe("Số: 112/BĐVĐ");
    expect(ws.getFormula("I20")).toBe("ROUND(H20*$E20*$D20,0)");
    expect(ws.getFormula("O24")).toBe("G24+I24");
    expect(ws.getFormula("I25")).toBeNull(); // dòng thừa không còn công thức
    expect(ws.getValue("C20")).toBe(10); // tổng SL thiết kế 5 × 2 tấn
    expect(ws.getValue("R20")).toBe("Móng nhà PHB");
    expect(ws.getValue("S20")).toBe("12/10/2026");
    expect(ws.getFormula("K21")).toBe("ROUND(J21*$E21*$D21,0)");
    expect(ws.merges()).toEqual(expect.arrayContaining(["C20:C30", "Q20:Q22", "Q23:Q24", "S20:S30"]));
    expect(ws.merges()).not.toContain("Q22:Q30");
    expect(await untouchedPartsEqual(bytes, out)).toEqual([]);
  });

  it("15 dòng: chèn 4 dòng, ô gộp dọc kéo dài, vùng in & gạch chân giữ nguyên", async () => {
    const out = await fillTemplate(bytes, map, reqBase(15, true));
    const ws = await openOut(out, map.sheet);
    expect(ws.getValue("B34")).toBe("Thép D38");
    expect(ws.getFormula("I34")).toBe("ROUND(H34*$E34*$D34,0)");
    expect(ws.merges()).toEqual(expect.arrayContaining(["C20:C34", "P20:P34", "R20:R34", "S20:S34", "A36:S36"]));
    expect(ws.getValue("C37")).toBe("Trần Văn B");
    expect(ws.getValue("K47")).toBe("Lê Văn C");
    const z = await JSZip.loadAsync(out);
    const wb = await z.file("xl/workbook.xml")!.async("string");
    expect(wb).toContain("$A$1:$S$52");
    expect(wb).toContain("$17:$19");
    const drawing = await z.file("xl/drawings/drawing1.xml")!.async("string");
    expect(drawing).toContain("Straight Connector");
    expect(await untouchedPartsEqual(bytes, out)).toEqual([]);
  });

  it("sai tên sheet báo lỗi rõ ràng", async () => {
    await expect(fillTemplate(bytes, { ...map, sheet: "Sheet1" }, reqBase(1, true))).rejects.toThrow(/Không có sheet/);
  });
});
