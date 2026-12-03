// Dựng file PDF phiếu đề nghị theo bố cục mẫu Thép / Khác, đóng dấu "ĐÃ DUYỆT" ở ô ký người đã duyệt.
import { readFileSync } from "node:fs";
import PdfPrinter from "pdfmake";
import type { Content, ContentTable, TableCell, TDocumentDefinitions } from "pdfmake/interfaces";
import type { ExportLine, ExportRequest } from "@/lib/excel/fill-template";
import { kgFromBars } from "@/lib/domain/steel";
import { FONT_FILES, MIN_ROWS, SIGNATURE_ROWS, STAMP_FILE, TEXT } from "./layout";

export interface Approval { name: string; at: string; comment?: string }
export interface PdfRequest extends ExportRequest {
  formType: "steel" | "other";
  /** key = signature_key của bước duyệt đã duyệt */
  approvals: Record<string, Approval>;
}

const printer = new PdfPrinter({ Times: FONT_FILES });
let stamp: string | null = null;
const stampData = () => (stamp ??= `data:image/png;base64,${readFileSync(STAMP_FILE).toString("base64")}`);

const dmy = (iso?: string | null) => (iso ? iso.slice(0, 10).split("-").reverse().join("/") : "");
const num = (n: number | null | undefined, digits = 0) =>
  n == null || Number.isNaN(n) ? "" : n.toLocaleString("vi-VN", { maximumFractionDigits: digits, minimumFractionDigits: 0 });

const H = (text: string, extra: Partial<TableCell & object> = {}): TableCell => ({ text, bold: true, alignment: "center", fillColor: "#dbeef4", ...extra }) as TableCell;
const C = (text: string | number, align: "left" | "center" | "right" = "center", extra: object = {}): TableCell =>
  ({ text: String(text ?? ""), alignment: align, ...extra }) as TableCell;
const empty = (): TableCell => ({ text: "" });
// bảng kẻ ô đầy đủ, lề trong hẹp để vừa khổ giấy
const TIGHT = { paddingLeft: () => 2, paddingRight: () => 2, paddingTop: () => 2, paddingBottom: () => 2 };

function header(req: PdfRequest): Content[] {
  const d = req.requestDate.split("-");
  return [
    {
      columns: [
        { width: "40%", stack: [
          { text: `CÔNG TY ${req.companyName.toUpperCase()}`, bold: true, alignment: "center" },
          { canvas: [{ type: "line", x1: 60, y1: 2, x2: 160, y2: 2, lineWidth: 0.7 }], alignment: "center", margin: [0, 0, 0, 2] },
          { text: `Số: ${req.requestNo || "......"}`, alignment: "center" },
        ] },
        { width: "*", stack: [
          { text: TEXT.nation, bold: true, alignment: "center" },
          { text: TEXT.motto, bold: true, alignment: "center", decoration: "underline" },
        ] },
      ],
    },
    { text: `${req.place ?? "Long Phú"}, ngày ${d[2]} tháng ${d[1]} năm ${d[0]}`, italics: true, alignment: "right", margin: [0, 6, 0, 6] },
    { text: req.formType === "steel" ? TEXT.titleSteel : TEXT.titleOther, bold: true, fontSize: 14, alignment: "center" },
    req.roundLabel ? { text: req.roundLabel, bold: true, alignment: "center" } : "",
    {
      columns: [
        { width: "30%", text: "" },
        { width: "auto", text: TEXT.to, margin: [0, 0, 6, 0] },
        { width: "*", stack: TEXT.toLines(req.projectName) },
      ],
      margin: [0, 4, 0, 4],
    },
    { text: `Người đề nghị: ${req.requesterName}` },
    { text: `Chức vụ: ${req.requesterPosition ?? ""}` },
    { text: `Dự án: ${req.projectName}` },
    { text: `${req.formType === "steel" ? "Gói thầu" : "Hạng mục"}: ${req.workItemName ?? ""}`, bold: true, color: "#c00000" },
    { text: TEXT.intro(req.companyName), margin: [0, 2, 0, 4], leadingIndent: 24 },
  ];
}

function otherTable(lines: ExportLine[]): ContentTable {
  const body: TableCell[][] = [
    [H("STT", { rowSpan: 2 }), H("Tên công cụ/ Thiết bị/ Vật tư", { rowSpan: 2 }), H("ĐVT", { rowSpan: 2 }), H("Số lượng", { colSpan: 2 }), empty(),
      H("Lũy kế đến hết kỳ trước", { rowSpan: 2 }), H("Lũy kế đến hết kỳ này", { rowSpan: 2 }),
      H("Nhãn hiệu, quy cách, thông số kỹ thuật", { rowSpan: 2 }), H("Mục đích sử dụng", { rowSpan: 2 }), H("Ngày đề nghị cấp", { rowSpan: 2 })],
    [empty(), empty(), empty(), H("Yêu cầu"), H("Duyệt"), empty(), empty(), empty(), empty(), empty()],
  ];
  const n = Math.max(lines.length, MIN_ROWS);
  for (let i = 0; i < n; i++) {
    const l = lines[i];
    body.push(l
      ? [C(i + 1), C(l.name, "left"), C(l.unit ?? ""), C(num(l.qtyRequested, 2), "right"), C(num(l.qtyApproved, 2), "right", { bold: true }),
          C(num(l.prevQty, 2), "right", { color: "#c00000" }), C(num(l.cumQty, 2), "right"),
          C(l.specText ?? "", "left"), C(l.purpose ?? "", "left"), C(dmy(l.neededDate), "center", { bold: true })]
      : Array.from({ length: 10 }, () => C(" ")));
  }
  return { table: { headerRows: 2, widths: [20, "*", 30, 42, 42, 46, 46, 76, 66, 52], body }, layout: TIGHT, fontSize: 9 };
}

function steelTable(lines: ExportLine[]): ContentTable {
  const body: TableCell[][] = [
    [H("STT", { rowSpan: 3 }), H("Tên công cụ/ Thiết bị/ Vật tư", { rowSpan: 3 }), H("Số lượng thiết kế", { rowSpan: 2 }),
      H("Tiêu chuẩn/ Quy cách", { rowSpan: 3 }), H("Đơn trọng (kg/m)", { rowSpan: 3 }), H("KL cấp đến CT hết kỳ trước", { colSpan: 2, rowSpan: 2 }), empty(),
      H("Số lượng kỳ này", { colSpan: 4 }), empty(), empty(), empty(), H("Tồn kho", { colSpan: 2, rowSpan: 2 }), empty(),
      H("KL đã cấp đến CT và đề xuất đến hết kỳ này", { colSpan: 2, rowSpan: 2 }), empty(), H("Tỉ lệ %", { rowSpan: 3 }),
      H("Nhãn hiệu, quy cách, thông số kỹ thuật", { rowSpan: 3 }), H("Mục đích sử dụng", { rowSpan: 3 }), H("Ngày đề nghị cấp", { rowSpan: 3 })],
    [empty(), empty(), empty(), empty(), empty(), empty(), empty(), H("Yêu cầu", { colSpan: 2 }), empty(), H("Duyệt", { colSpan: 2 }), empty(),
      empty(), empty(), empty(), empty(), empty(), empty(), empty(), empty()],
    [empty(), empty(), H("ĐVT: Tấn"), empty(), empty(), H("Cây"), H("Kg"), H("Cây"), H("Kg"), H("Cây"), H("Kg"), H("Cây"), H("Kg"),
      H("Cây, cái"), H("Kg"), empty(), empty(), empty(), empty()],
  ];
  const n = Math.max(lines.length, MIN_ROWS);
  // các cột gộp dọc như mẫu: SL thiết kế, tỉ lệ, mục đích, ngày (lấy giá trị chung của phiếu)
  const designT = lines.reduce((s, l) => s + (l.designQtyT ?? 0), 0);
  const ratio = lines.find((l) => l.ratio != null)?.ratio ?? null;
  const purpose = Array.from(new Set(lines.map((l) => l.purpose).filter(Boolean))).join("; ");
  const needed = lines.map((l) => l.neededDate).filter(Boolean).sort()[0] ?? null;
  for (let i = 0; i < n; i++) {
    const l = lines[i];
    const block = (text: string): TableCell => (i === 0 ? { text, rowSpan: n, alignment: "center", margin: [0, 8, 0, 0] } as TableCell : empty());
    if (!l) {
      body.push([C(" "), C(""), block(""), C(""), C(""), C(""), C(""), C(""), C(""), C(""), C(""), C(""), C(""), C(""), C(""),
        block(""), C(""), block(""), block("")]);
      continue;
    }
    const kgReq = kgFromBars(l.qtyRequested, l.barLengthM ?? null, l.unitWeight ?? null);
    const kgApp = kgFromBars(l.qtyApproved ?? null, l.barLengthM ?? null, l.unitWeight ?? null);
    body.push([
      C(i + 1), C(l.name, "left"), block(designT ? num(designT, 2) : ""), C(l.barLengthM ? `${num(l.barLengthM, 1)}m` : ""),
      C(num(l.unitWeight, 3)), C(num(l.prevPcs), "right", { color: "#c00000" }), C(num(l.prevKg), "right", { color: "#c00000" }),
      C(num(l.qtyRequested), "right", { bold: true }), C(num(kgReq), "right"), C(num(l.qtyApproved), "right", { bold: true }),
      C(num(kgApp), "right", { bold: true }), C(num(l.stockPcs), "right"), C(num(l.stockKg), "right"),
      C(num((l.prevPcs ?? 0) + (l.qtyRequested ?? 0)), "right"), C(num((l.prevKg ?? 0) + (kgReq ?? 0)), "right"),
      block(ratio != null ? `${num(ratio * 100, 1)}%` : ""), C(l.specText ?? ""), block(purpose), block(dmy(needed)),
    ]);
  }
  return {
    table: { headerRows: 3, widths: [14, "*", 30, 30, 30, 26, 30, 28, 32, 28, 32, 26, 30, 30, 34, 28, 50, 50, 42], body },
    layout: TIGHT,
    fontSize: 7.5,
  };
}

function signatureBlock(req: PdfRequest): Content[] {
  const stampW = req.formType === "steel" ? 72 : 96;
  const gap = req.formType === "steel" ? 44 : 62;
  const slot = (key: string, title: string): Content => {
    const a = req.approvals[key];
    const name = key === "requester" ? req.requesterName : a?.name ?? "";
    return {
      stack: [
        { text: title, bold: true, alignment: "center" },
        a
          ? { stack: [
              { image: stampData(), width: stampW, alignment: "center", margin: [0, 4, 0, 0] },
              { text: `Ngày ${dmy(a.at)}`, fontSize: 8, italics: true, alignment: "center", color: "#c8102e" },
              a.comment ? { text: `“${a.comment}”`, fontSize: 8, italics: true, alignment: "center", margin: [0, 2, 0, 0] } : "",
            ], margin: [0, 0, 0, 4] }
          : { text: "", margin: [0, 0, 0, gap] },
        { text: name, bold: true, alignment: "center" },
      ],
      unbreakable: true,
    } as Content;
  };
  return SIGNATURE_ROWS.map((row) => ({
    columns: row.flatMap((g) =>
      g.group
        ? [{ width: "*", stack: [{ text: g.group, bold: true, alignment: "center", margin: [0, 0, 0, 2] },
            { columns: g.slots.map((s) => ({ width: "*", ...(slot(s.key, s.title) as object) })) }] }]
        : g.slots.map((s) => ({ width: "*", ...(slot(s.key, s.title) as object) })),
    ),
    columnGap: 8,
    margin: [0, req.formType === "steel" ? 4 : 10, 0, 0],
    unbreakable: true,
  }) as Content);
}

export function requestPdfDefinition(req: PdfRequest): TDocumentDefinitions {
  const steel = req.formType === "steel";
  return {
    pageSize: "A4",
    pageOrientation: steel ? "landscape" : "portrait",
    pageMargins: steel ? [24, 20, 24, 20] : [28, 28, 28, 28],
    defaultStyle: { font: "Times", fontSize: steel ? 9.5 : 11, lineHeight: steel ? 1.05 : 1.1 },
    info: { title: `Phiếu đề nghị ${req.requestNo || ""}`.trim(), author: "BDCC" },
    content: [
      ...header(req),
      steel ? steelTable(req.lines) : otherTable(req.lines),
      { text: `- Địa điểm giao hàng: ${req.deliveryPlace ?? ""}`, margin: [0, 6, 0, 0] },
      { text: `- Người nhận hàng: ${req.receiverName ?? ""}` },
      { text: `- Số vật tư nói trên sẽ được ${steel ? TEXT.debitSteel : TEXT.debitOther} cho Công ty ${req.debitCompany ?? req.companyName}` },
      { text: TEXT.closing },
      ...signatureBlock(req),
    ],
  };
}

export function renderRequestPdf(req: PdfRequest): Promise<Buffer> {
  return new Promise((resolve, reject) => {
    const doc = printer.createPdfKitDocument(requestPdfDefinition(req));
    const chunks: Buffer[] = [];
    doc.on("data", (c: Buffer) => chunks.push(c));
    doc.on("end", () => resolve(Buffer.concat(chunks)));
    doc.on("error", reject);
    doc.end();
  });
}
