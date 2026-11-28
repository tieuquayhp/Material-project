// Điền một phiếu đề nghị vào mẫu Excel (Thép hoặc Khác) — constitution III.
import { XlsxPackage } from "./ooxml/package";
import { Worksheet, type CellValue } from "./ooxml/sheet";
import { parseAddr, numToCol } from "./ooxml/refs";
import type { TemplateMap } from "./template-map";

export interface ExportLine {
  name: string;
  unit?: string;
  qtyRequested: number;
  qtyApproved?: number | null;
  specText?: string;
  purpose?: string;
  neededDate?: string | null; // yyyy-mm-dd
  designQtyT?: number | null;
  barLengthM?: number | null;
  unitWeight?: number | null;
  prevPcs?: number | null;
  prevKg?: number | null;
  /** lũy kế theo ĐVT của dòng (phiếu Khác) */
  prevQty?: number | null;
  cumQty?: number | null;
  stockPcs?: number | null;
  stockKg?: number | null;
  ratio?: number | null;
}

export interface ExportRequest {
  requestNo: string;
  requestDate: string; // yyyy-mm-dd
  place?: string;
  roundLabel?: string;
  companyName: string;
  projectName: string;
  requesterName: string;
  requesterPosition?: string;
  workItemName?: string;
  deliveryPlace?: string;
  receiverName?: string;
  debitCompany?: string;
  lines: ExportLine[];
  /** key theo map.signatures, vd { chi_huy_truong: "Nguyễn Văn B" } */
  signatures?: Record<string, string>;
}

const toDate = (iso: string) => {
  const [y, m, d] = iso.split("-").map(Number);
  return new Date(y, m - 1, d);
};
// Ngày trong bảng ghi dạng chữ dd/mm/yyyy: ô mẫu không có định dạng ngày nên ghi số serial sẽ hiện 46307.
const dmy = (iso: string) => iso.slice(0, 10).split("-").reverse().join("/");

function fmt(tpl: string, vars: Record<string, string>): string {
  return tpl.replace(/\{(\w+)\}/g, (_m, k: string) => vars[k] ?? "");
}

/** Gộp nhiều giá trị của các dòng vào một ô gộp dọc (cột "khối"). */
function blockValue(field: string, lines: ExportLine[]): CellValue {
  const vals = lines.map((l) => (l as unknown as Record<string, unknown>)[field]).filter((v) => v != null && v !== "");
  if (!vals.length) return null;
  if (field === "neededDate") return dmy((vals as string[]).sort()[0]);
  if (typeof vals[0] === "number") {
    return field === "ratio" ? (vals[0] as number) : (vals as number[]).reduce((a, b) => a + b, 0);
  }
  return Array.from(new Set(vals as string[])).join("; ");
}

export async function fillTemplate(templateBytes: Uint8Array | ArrayBuffer, map: TemplateMap, req: ExportRequest) {
  const pkg = await XlsxPackage.load(templateBytes);
  const ws = await Worksheet.open(pkg, map.sheet);
  const L = map.lines;
  const n = req.lines.length;

  // 1. chèn thêm dòng nếu phiếu dài hơn mẫu (chèn trước dòng cuối của khối để ô gộp dọc tự kéo dài)
  const extra = Math.max(0, n - L.capacity);
  const lastRow = L.firstRow + L.capacity - 1;
  if (extra) await ws.insertRows(lastRow, extra, L.templateRow);
  const rows = Math.max(n, L.capacity);
  const blockEnd = L.firstRow + rows - 1;

  // 2. đầu phiếu và chân phiếu: chỉ ghi các ô khai báo trong map
  const d = toDate(req.requestDate);
  const vars: Record<string, string> = {
    ...Object.fromEntries(Object.entries(req).filter(([, v]) => typeof v === "string")),
    companyNameUpper: req.companyName.toUpperCase(),
    place: req.place ?? "Long Phú",
    dd: String(d.getDate()).padStart(2, "0"),
    mm: String(d.getMonth() + 1).padStart(2, "0"),
    yyyy: String(d.getFullYear()),
  };
  for (const [cell, tpl] of Object.entries(map.header)) {
    const { col, row } = parseAddr(cell);
    // ô chân phiếu nằm dưới khối dòng → dịch theo số dòng đã chèn
    const r = row > lastRow ? row + extra : row;
    ws.setValue(`${numToCol(col)}${r}`, fmt(tpl, vars), { force: true });
  }
  for (const [key, cell] of Object.entries(map.signatures)) {
    const name = req.signatures?.[key];
    if (name == null) continue;
    const { col, row } = parseAddr(cell);
    ws.setValue(`${numToCol(col)}${row > lastRow ? row + extra : row}`, name, { force: true });
  }

  // 3. dòng vật tư
  const fieldByCol = Object.fromEntries(Object.entries(L.columns).map(([f, c]) => [c, f]));
  for (let i = 0; i < rows; i++) {
    const r = L.firstRow + i;
    const line = req.lines[i];
    for (const [field, c] of Object.entries(L.columns)) {
      if (L.blockColumns.includes(c)) continue;
      let v: CellValue = null;
      if (line) {
        if (field === "lineNo") v = i + 1;
        else {
          const raw = (line as unknown as Record<string, unknown>)[field];
          v = raw == null ? null : field === "neededDate" ? dmy(raw as string) : (raw as CellValue);
        }
      }
      ws.setValue(`${c}${r}`, v, { force: true });
    }
    for (const [c, f] of Object.entries(L.formulas)) {
      if (line) ws.setFormula(`${c}${r}`, f.replace(/\{r\}/g, String(r)));
      else ws.setValue(`${c}${r}`, null, { force: true });
    }
  }
  for (const c of L.blockColumns) ws.setValue(`${c}${L.firstRow}`, blockValue(fieldByCol[c], req.lines), { force: true });

  // 4. cột cần gộp lại theo nhóm giá trị liên tiếp giống nhau (vd quy cách thép)
  for (const c of L.regroupColumns) {
    for (const m of ws.merges()) {
      const [a, b] = m.split(":");
      if (!b) continue;
      const pa = parseAddr(a), pb = parseAddr(b);
      if (numToCol(pa.col) === c && numToCol(pb.col) === c && pa.row >= L.firstRow && pb.row <= blockEnd) ws.removeMerge(m);
    }
    let start = L.firstRow;
    for (let r = L.firstRow + 1; r <= blockEnd + 1; r++) {
      const prev = ws.getValue(`${c}${start}`);
      const cur = r <= blockEnd ? ws.getValue(`${c}${r}`) : Symbol();
      if (cur === prev && prev != null && prev !== "" && r <= Math.min(blockEnd, L.firstRow + n - 1)) {
        ws.setValue(`${c}${r}`, null, { force: true });
        continue;
      }
      if (r - 1 > start) ws.addMerge(`${c}${start}:${c}${r - 1}`);
      start = r;
    }
  }

  return pkg.save();
}
