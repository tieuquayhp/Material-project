// Tạo "mẫu sạch" từ 2 file mẫu gốc (T059): xoá dữ liệu mẫu, tên người, defined name rác; giữ nguyên định dạng.
// Dùng: pnpm tsx scripts/clean-templates.ts   → ghi templates/excel/*.clean.xlsx (không ghi đè file gốc)
// Lưu ý: map Khác đã theo bố cục có 2 cột lũy kế. Muốn tạo lại mẫu Khác: chạy script này với bản khac.map.json cũ (git, trước cột lũy kế),
// rồi chạy python3 scripts/khac-them-cot-luy-ke.py <mẫu sạch cũ> templates/excel/de-xuat-vat-tu-khac.clean.xlsx
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { XlsxPackage, NS } from "../src/lib/excel/ooxml/package";
import { Worksheet } from "../src/lib/excel/ooxml/sheet";
import { parseTemplateMap } from "../src/lib/excel/template-map";

// ---- cấu hình ----
const DIR = path.join(process.cwd(), "templates", "excel");
const MAPS = ["thep.map.json", "khac.map.json"];
const EXTRA_CLEAR: Record<string, string[]> = { "khac.map.json": ["M29"] }; // ô rác ngoài vùng in
const EXTRA_MERGE: Record<string, string[]> = { "khac.map.json": ["H40:I40"] }; // ô tên người đề nghị quá hẹp

async function clean(mapFile: string) {
  const map = parseTemplateMap(JSON.parse(readFileSync(path.join(DIR, mapFile), "utf8")));
  // map.file trỏ tới mẫu sạch; file gốc cùng tên bỏ ".clean"
  const srcName = map.file.replace(/\.clean\.xlsx$/, ".xlsx");
  const src = path.join(DIR, srcName);
  if (!existsSync(src)) throw new Error(`Không tìm thấy ${src}`);
  const pkg = await XlsxPackage.load(readFileSync(src));
  const ws = await Worksheet.open(pkg, map.sheet);

  // 1. đầu/chân phiếu: giữ phần chữ cố định, bỏ giá trị mẫu ({...} để trống)
  for (const [cell, tpl] of Object.entries(map.header)) ws.setValue(cell, tpl.replace(/\{\w+\}/g, ""), { force: true });
  // 2. ô chữ ký: xoá tên người ký mẫu
  for (const cell of Object.values(map.signatures)) ws.setValue(cell, null, { force: true });
  // 3. dòng vật tư mẫu: xoá cả giá trị và công thức (khi xuất, công thức được ghi lại theo map), giữ định dạng
  const L = map.lines;
  const cols = new Set([...Object.values(L.columns), ...Object.keys(L.formulas)]);
  for (let r = L.firstRow; r < L.firstRow + L.capacity; r++) {
    for (const c of cols) ws.setValue(`${c}${r}`, null, { force: true });
  }
  for (const m of EXTRA_MERGE[mapFile] ?? []) if (!ws.merges().includes(m)) ws.addMerge(m);
  for (const a of EXTRA_CLEAR[mapFile] ?? []) ws.setValue(a, null, { force: true });

  // 4. defined name: chỉ giữ vùng in / tiêu đề in (_xlnm.*), bỏ tên rác ẩn
  const wb = await pkg.xml("xl/workbook.xml");
  const names = Array.from(wb.getElementsByTagNameNS(NS.main, "definedName"));
  let removed = 0;
  for (const n of names) {
    if (!(n.getAttribute("name") ?? "").startsWith("_xlnm.")) { n.parentNode?.removeChild(n); removed++; }
  }
  if (removed) pkg.touch("xl/workbook.xml", wb);

  // 5. sharedStrings: bỏ chuỗi không còn ô nào dùng (tên người, vật tư mẫu)
  const sheetPath = await pkg.sheetPath(map.sheet);
  const sheet = await pkg.xml(sheetPath);
  if (pkg.has("xl/sharedStrings.xml")) {
    const sst = await pkg.xml("xl/sharedStrings.xml");
    const sis = Array.from(sst.getElementsByTagNameNS(NS.main, "si"));
    const cells = Array.from(sheet.getElementsByTagNameNS(NS.main, "c")).filter((c) => c.getAttribute("t") === "s");
    const used = new Map<number, number>();
    for (const c of cells) {
      const v = c.getElementsByTagNameNS(NS.main, "v")[0];
      const old = Number(v.textContent);
      if (!used.has(old)) used.set(old, used.size);
      v.textContent = String(used.get(old));
    }
    const root = sst.documentElement!;
    sis.forEach((si) => root.removeChild(si));
    for (const old of used.keys()) root.appendChild(sis[old]);
    root.setAttribute("count", String(cells.length));
    root.setAttribute("uniqueCount", String(used.size));
    pkg.touch("xl/sharedStrings.xml", sst);
    pkg.touch(sheetPath, sheet);
    console.log(`${map.file}: bỏ ${sis.length - used.size}/${sis.length} chuỗi, ${removed} defined name`);
  }

  // 6. thông tin tác giả trong docProps
  if (pkg.has("docProps/core.xml")) {
    const core = await pkg.xml("docProps/core.xml");
    for (const tag of ["creator", "lastModifiedBy"]) {
      for (const el of Array.from(core.getElementsByTagName("*")).filter((e) => e.localName === tag)) el.textContent = "BDCC";
    }
    pkg.touch("docProps/core.xml", core);
  }

  const out = path.join(DIR, srcName.replace(/\.xlsx$/, ".clean.xlsx"));
  writeFileSync(out, await pkg.save());
  console.log(`→ ${path.relative(process.cwd(), out)}`);
}

(async () => {
  for (const m of MAPS) await clean(m);
})().catch((e) => {
  console.error("Lỗi:", e instanceof Error ? e.message : e);
  process.exit(1);
});
