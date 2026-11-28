// File mẫu nhập dòng vật tư cho phiếu đề nghị, và đọc lại file người dùng đã điền.
// Mẫu có sheet "Danh mục" chứa danh mục vật tư; cột Tên vật tư là danh sách chọn từ sheet đó,
// cột Mã, ĐVT (và quy cách thép) tự điền bằng công thức nên người dùng không phải gõ tay.
import ExcelJS from "exceljs";
import {
  buildMatcher,
  fold,
  type CatalogMaterial,
  type MatchHow,
} from "@/lib/domain/material-match";

export type FormType = "steel" | "other";
const TITLE_PREFIX = "MAU_NHAP_VAT_TU_PDN:";
const HEADER_ROW = 4;
const FIRST_ROW = 5;
const ROWS = 200;
const CAT = "Danh mục";

type Col = { key: ColKey; header: string; width: number; num?: boolean; date?: boolean };
type ColKey =
  | "stt"
  | "code"
  | "name"
  | "unit"
  | "qty"
  | "barLengthM"
  | "unitWeight"
  | "designQtyT"
  | "stockPcs"
  | "stockKg"
  | "specText"
  | "purpose"
  | "neededDate";

const COLS: Record<FormType, Col[]> = {
  other: [
    { key: "stt", header: "STT", width: 6 },
    { key: "code", header: "Mã vật tư (tự điền)", width: 14 },
    { key: "name", header: "Tên vật tư (*)", width: 48 },
    { key: "unit", header: "ĐVT (tự điền)", width: 10 },
    { key: "qty", header: "Số lượng (*)", width: 12, num: true },
    { key: "specText", header: "Nhãn hiệu, quy cách", width: 26 },
    { key: "purpose", header: "Mục đích sử dụng", width: 30 },
    { key: "neededDate", header: "Ngày đề nghị cấp", width: 14, date: true },
  ],
  steel: [
    { key: "stt", header: "STT", width: 6 },
    { key: "code", header: "Mã vật tư (tự điền)", width: 14 },
    { key: "name", header: "Tên vật tư (*)", width: 40 },
    { key: "qty", header: "Số cây yêu cầu (*)", width: 12, num: true },
    { key: "barLengthM", header: "Dài cây m (tự điền)", width: 12, num: true },
    { key: "unitWeight", header: "Đơn trọng kg/m (tự điền)", width: 14, num: true },
    { key: "designQtyT", header: "SL thiết kế (tấn)", width: 12, num: true },
    { key: "stockPcs", header: "Tồn kho (cây)", width: 12, num: true },
    { key: "stockKg", header: "Tồn kho (kg)", width: 12, num: true },
    { key: "specText", header: "Nhãn hiệu, quy cách", width: 22 },
    { key: "purpose", header: "Mục đích sử dụng", width: 26 },
    { key: "neededDate", header: "Ngày đề nghị cấp", width: 14, date: true },
  ],
};
// cột của sheet Danh mục: A mã, B tên, C ĐVT, D dài cây, E đơn trọng, F tên gọi khác
const LOOKUP: Partial<Record<ColKey, string>> = {
  code: "A",
  unit: "C",
  barLengthM: "D",
  unitWeight: "E",
};

export async function buildImportTemplate(type: FormType, materials: CatalogMaterial[]) {
  const wb = new ExcelJS.Workbook();
  wb.title = TITLE_PREFIX + type;
  wb.creator = "Quản lý văn phòng dự án";
  const list = materials
    .filter((m) => type !== "steel" || m.is_steel)
    .sort((a, b) => a.name.localeCompare(b.name, "vi"));
  const cols = COLS[type];
  const colOf = (k: ColKey) => String.fromCharCode(65 + cols.findIndex((c) => c.key === k));

  const ws = wb.addWorksheet("Nhập vật tư", {
    views: [{ state: "frozen", ySplit: HEADER_ROW }],
    pageSetup: { orientation: "landscape", fitToPage: true, fitToWidth: 1, fitToHeight: 0 },
  });
  ws.columns = cols.map((c) => ({ width: c.width }));
  ws.getCell("A1").value =
    `MẪU NHẬP VẬT TƯ PHIẾU ĐỀ NGHỊ (${type === "steel" ? "THÉP" : "VẬT TƯ KHÁC"})`;
  ws.getCell("A1").font = { bold: true, size: 14 };
  ws.getCell("A2").value =
    "Chọn Tên vật tư trong danh sách (bấm vào ô, chọn mũi tên). Mã, ĐVT tự điền theo danh mục. " +
    "Vật tư chưa có trong danh mục thì gõ tên mới và tự nhập ĐVT, khi nhập vào phiếu sẽ được hỏi lại. Cột có (*) bắt buộc.";
  ws.getCell("A2").font = { italic: true, color: { argb: "FF555555" } };
  ws.mergeCells(2, 1, 2, cols.length);
  ws.getRow(2).height = 32;
  ws.getCell("A2").alignment = { wrapText: true, vertical: "top" };

  const head = ws.getRow(HEADER_ROW);
  cols.forEach((c, i) => {
    const cell = head.getCell(i + 1);
    cell.value = c.header;
    cell.font = { bold: true, color: { argb: "FFFFFFFF" } };
    cell.fill = { type: "pattern", pattern: "solid", fgColor: { argb: "FF1F4E79" } };
    cell.alignment = { horizontal: "center", vertical: "middle", wrapText: true };
  });
  head.height = 32;

  const last = list.length + 1;
  const nameCol = colOf("name");
  for (let r = FIRST_ROW; r < FIRST_ROW + ROWS; r++) {
    const row = ws.getRow(r);
    cols.forEach((c, i) => {
      const cell = row.getCell(i + 1);
      cell.border = {
        top: { style: "thin", color: { argb: "FFD0D7E2" } },
        bottom: { style: "thin", color: { argb: "FFD0D7E2" } },
        left: { style: "thin", color: { argb: "FFD0D7E2" } },
        right: { style: "thin", color: { argb: "FFD0D7E2" } },
      };
      if (c.num) cell.numFmt = "#,##0.###";
      if (c.date) cell.numFmt = "dd/mm/yyyy";
      const lk = LOOKUP[c.key];
      if (c.key === "stt")
        cell.value = { formula: `IF(${nameCol}${r}="","",ROW()-${FIRST_ROW - 1})` };
      else if (lk && list.length)
        // công thức tra danh mục; vật tư mới thì người dùng ghi đè trực tiếp lên ô
        cell.value = {
          formula: `IF(${nameCol}${r}="","",IFERROR(INDEX('${CAT}'!$${lk}$2:$${lk}$${last},MATCH(${nameCol}${r},'${CAT}'!$B$2:$B$${last},0))${c.num ? "" : '&""'},""))`,
        };
      if (lk) cell.fill = { type: "pattern", pattern: "solid", fgColor: { argb: "FFF3F6FA" } };
    });
    if (list.length)
      row.getCell(nameCol.charCodeAt(0) - 64).dataValidation = {
        type: "list",
        allowBlank: true,
        formulae: [`'${CAT}'!$B$2:$B$${last}`],
        // chỉ cảnh báo để vẫn gõ được vật tư mới
        errorStyle: "warning",
        showErrorMessage: true,
        errorTitle: "Tên chưa có trong danh mục",
        error:
          "Tên này chưa có trong danh mục vật tư. Chọn Có để giữ tên mới, hoặc Không để chọn lại trong danh sách.",
      };
  }

  const cat = wb.addWorksheet(CAT, { views: [{ state: "frozen", ySplit: 1 }] });
  cat.columns = [
    { header: "Mã", width: 14 },
    { header: "Tên vật tư", width: 50 },
    { header: "ĐVT", width: 10 },
    { header: "Dài cây (m)", width: 12 },
    { header: "Đơn trọng (kg/m)", width: 14 },
    { header: "Tên gọi khác", width: 40 },
  ];
  cat.getRow(1).font = { bold: true };
  for (const m of list)
    cat.addRow([
      m.code ?? "",
      m.name,
      m.unit,
      m.steel_length_m ?? null,
      m.steel_unit_weight ?? null,
      (m.aliases ?? []).join("; "),
    ]);
  // khoá sheet danh mục để không sửa nhầm (không đặt mật khẩu)
  await cat.protect("", { selectLockedCells: true, selectUnlockedCells: true, autoFilter: true });
  cat.autoFilter = { from: "A1", to: `F${last}` };

  return Buffer.from(await wb.xlsx.writeBuffer());
}

// ---------- đọc file ----------
export type ImportRow = {
  rowNo: number;
  code: string;
  name: string;
  unit: string;
  qty: number | null;
  barLengthM: number | null;
  unitWeight: number | null;
  designQtyT: number | null;
  stockPcs: number | null;
  stockKg: number | null;
  specText: string;
  purpose: string;
  neededDate: string;
  materialId: string | null;
  how: MatchHow | null;
  suggestions: { id: string; name: string; unit: string }[];
  problems: string[];
};
export type ImportResult = { fileType: FormType | null; rows: ImportRow[]; warning?: string };

// nhận diện cột theo tiêu đề (bỏ dấu), để file cũ hoặc đổi thứ tự cột vẫn đọc được
const HEADER_KEYS: [ColKey, RegExp][] = [
  ["stt", /^(stt|tt)$/],
  ["code", /^ma( vat tu)?\b/],
  ["name", /ten vat tu|^ten\b|vat tu/],
  ["unit", /^dvt|don vi/],
  ["qty", /so cay|so luong|^sl yeu cau|^kl yeu cau/],
  ["barLengthM", /dai cay|chieu dai/],
  ["unitWeight", /don trong|trong luong/],
  ["designQtyT", /thiet ke/],
  ["stockPcs", /ton kho.*cay/],
  ["stockKg", /ton kho.*kg/],
  ["specText", /nhan hieu|quy cach/],
  ["purpose", /muc dich/],
  ["neededDate", /ngay/],
];

const text = (v: ExcelJS.CellValue): string => {
  if (v == null) return "";
  if (v instanceof Date) return v.toISOString().slice(0, 10);
  if (typeof v === "object") {
    if ("result" in v) return text((v as { result?: ExcelJS.CellValue }).result ?? null);
    if ("richText" in v) return v.richText.map((t) => t.text).join("");
    if ("text" in v) return String((v as { text: string }).text);
    return "";
  }
  return String(v).trim();
};
const number = (v: ExcelJS.CellValue): number | null => {
  const raw = typeof v === "object" && v && "result" in v ? (v as { result?: unknown }).result : v;
  if (typeof raw === "number") return raw;
  const s = text(v).replace(/\s/g, "");
  if (!s) return null;
  // kiểu Việt Nam 1.234,5 / 1.200; kiểu Anh 1,234.5; còn lại 12,5 hoặc 12.5
  const norm = /^-?\d{1,3}(\.\d{3})+(,\d+)?$/.test(s)
    ? s.replace(/\./g, "").replace(",", ".")
    : /^-?\d{1,3}(,\d{3})+(\.\d+)?$/.test(s)
      ? s.replace(/,/g, "")
      : s.replace(",", ".");
  const n = Number(norm);
  return Number.isFinite(n) ? n : NaN;
};
const isoDate = (v: ExcelJS.CellValue): string => {
  const raw = typeof v === "object" && v && "result" in v ? (v as { result?: unknown }).result : v;
  if (raw instanceof Date) return raw.toISOString().slice(0, 10);
  if (typeof raw === "number" && raw > 20000 && raw < 80000)
    return new Date(Date.UTC(1899, 11, 30) + raw * 86400e3).toISOString().slice(0, 10);
  const s = text(v);
  const m = s.match(/^(\d{1,2})[/.-](\d{1,2})[/.-](\d{4})$/);
  if (m) return `${m[3]}-${m[2].padStart(2, "0")}-${m[1].padStart(2, "0")}`;
  if (/^\d{4}-\d{2}-\d{2}$/.test(s)) return s;
  return s ? "?" : "";
};

export async function parseImportFile(
  buf: ArrayBuffer,
  formType: FormType,
  materials: CatalogMaterial[],
): Promise<ImportResult> {
  const wb = new ExcelJS.Workbook();
  try {
    await wb.xlsx.load(buf);
  } catch {
    throw new Error("Không đọc được file. Hãy dùng file .xlsx (Excel 2007 trở lên).");
  }
  const fileType = wb.title?.startsWith(TITLE_PREFIX)
    ? (wb.title.slice(TITLE_PREFIX.length) as FormType)
    : null;

  // tìm sheet và dòng tiêu đề có cột Tên vật tư
  let ws: ExcelJS.Worksheet | undefined;
  let headerRow = 0;
  let map = new Map<ColKey, number>();
  for (const s of wb.worksheets) {
    if (s.name === CAT) continue;
    for (let r = 1; r <= Math.min(20, s.rowCount); r++) {
      const m = new Map<ColKey, number>();
      s.getRow(r).eachCell((cell, c) => {
        const h = fold(text(cell.value));
        const hit = HEADER_KEYS.find(([k, re]) => !m.has(k) && re.test(h));
        if (hit) m.set(hit[0], c);
      });
      if (m.has("name") && m.has("qty")) {
        ws = s;
        headerRow = r;
        map = m;
        break;
      }
    }
    if (ws) break;
  }
  if (!ws)
    throw new Error(
      "Không tìm thấy dòng tiêu đề có cột Tên vật tư và Số lượng. Hãy dùng file mẫu tải từ phiếu.",
    );

  const match = buildMatcher(
    formType === "steel" ? materials.filter((m) => m.is_steel) : materials,
  );
  const rows: ImportRow[] = [];
  const get = (row: ExcelJS.Row, k: ColKey) => (map.has(k) ? row.getCell(map.get(k)!).value : null);
  for (let r = headerRow + 1; r <= ws.rowCount && rows.length < 500; r++) {
    const row = ws.getRow(r);
    const name = text(get(row, "name")).replace(/\s+/g, " ");
    const qty = number(get(row, "qty"));
    if (!name && qty == null) continue;
    const res = match(text(get(row, "code")), name);
    const m = res.material;
    const problems: string[] = [];
    if (!name) problems.push("Thiếu tên vật tư");
    if (qty == null) problems.push("Thiếu số lượng");
    else if (!(qty > 0)) problems.push("Số lượng phải là số lớn hơn 0");
    const nd = isoDate(get(row, "neededDate"));
    if (nd === "?") problems.push("Ngày đề nghị cấp không đúng dạng dd/mm/yyyy");
    const n = (k: ColKey) => {
      const v = number(get(row, k));
      return v == null || Number.isNaN(v) ? null : v;
    };
    rows.push({
      rowNo: r,
      code: text(get(row, "code")),
      name,
      unit: text(get(row, "unit")) || m?.unit || "",
      qty: qty == null || Number.isNaN(qty) ? null : qty,
      barLengthM: n("barLengthM") ?? m?.steel_length_m ?? null,
      unitWeight: n("unitWeight") ?? m?.steel_unit_weight ?? null,
      designQtyT: n("designQtyT"),
      stockPcs: n("stockPcs"),
      stockKg: n("stockKg"),
      specText: text(get(row, "specText")),
      purpose: text(get(row, "purpose")),
      neededDate: nd === "?" ? "" : nd,
      materialId: m?.id ?? null,
      how: res.how,
      suggestions: res.suggestions.map((s) => ({ id: s.id, name: s.name, unit: s.unit })),
      problems,
    });
  }
  return {
    fileType,
    rows,
    warning:
      fileType && fileType !== formType
        ? `File là mẫu ${fileType === "steel" ? "Thép" : "Vật tư khác"}, khác loại phiếu đang lập.`
        : undefined,
  };
}
