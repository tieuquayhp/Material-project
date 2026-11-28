// Điền dữ liệu vào mẫu Word đã đặt sẵn {{placeholder}} (xem scripts/prepare-gate-templates.py).
// Chỉ thay chữ trong word/document.xml, giữ nguyên định dạng, bảng, logo của mẫu gốc.
import { readFile } from "node:fs/promises";
import path from "node:path";
import JSZip from "jszip";

export const WORD_TEMPLATE_DIR = path.join(process.cwd(), "templates", "word");

type Vals = Record<string, string | number | null | undefined>;

const esc = (s: string) =>
  s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");

/** Thay {{key}} (key có thể có tiền tố "m.") bằng giá trị; placeholder không có giá trị thành rỗng */
export function fillText(xml: string, vals: Vals, prefix = ""): string {
  const re = new RegExp(`\\{\\{${prefix.replace(".", "\\.")}([a-z_]+)\\}\\}`, "g");
  return xml.replace(re, (_, k: string) => esc(String(vals[k] ?? "")));
}

/** Tìm phần tử <tag> bao quanh vị trí idx (dùng cho w:tr, w:p) */
function enclosing(xml: string, idx: number, tag: string): [number, number] | null {
  let start = idx;
  for (;;) {
    start = xml.lastIndexOf(`<${tag}`, start - 1);
    if (start < 0) return null;
    const ch = xml[start + tag.length + 1];
    if (ch === " " || ch === ">") break; // bỏ qua <w:trPr, <w:pPr…
  }
  const end = xml.indexOf(`</${tag}>`, idx);
  return end < 0 ? null : [start, end + tag.length + 3];
}

/** Nhân dòng/đoạn mẫu chứa {{prefix.…}} theo danh sách; thêm dòng trống cho đủ minRows */
export function repeat(xml: string, tag: "w:tr" | "w:p", prefix: string, items: Vals[], minRows = 0): string {
  const idx = xml.indexOf(`{{${prefix}.`);
  if (idx < 0) return xml;
  const span = enclosing(xml, idx, tag);
  if (!span) return xml;
  const tpl = xml.slice(span[0], span[1]);
  const rows = [...items];
  while (rows.length < minRows) rows.push({ no: rows.length + 1 });
  const out = rows.map((v) => fillText(tpl, v, `${prefix}.`)).join("");
  return xml.slice(0, span[0]) + out + xml.slice(span[1]);
}

/** Lặp toàn bộ nội dung trang (giữ sectPr cuối) cho từng bản ghi, ngắt trang giữa các bản */
export function repeatBody(xml: string, prefix: string, items: Vals[]): string {
  const b0 = xml.indexOf("<w:body>") + "<w:body>".length;
  const sect = xml.lastIndexOf("<w:sectPr");
  const body = xml.slice(b0, sect);
  // bản thứ 2 trở đi bắt đầu trang mới: thêm pageBreakBefore vào đoạn đầu (không chèn đoạn trống làm tràn trang)
  const newPage = body.replace(/<w:p( [^>]*)?>(<w:pPr>)?/, (m, attrs = "", ppr) =>
    `<w:p${attrs}><w:pPr><w:pageBreakBefore/>${ppr ? "" : "</w:pPr>"}`,
  );
  const out = items.map((v, i) => fillText(i ? newPage : body, v, `${prefix}.`)).join("");
  return xml.slice(0, b0) + out + xml.slice(sect);
}

export async function renderDocx(file: string, edit: (xml: string) => string): Promise<Buffer> {
  const zip = await JSZip.loadAsync(await readFile(path.join(WORD_TEMPLATE_DIR, file)));
  const doc = zip.file("word/document.xml");
  if (!doc) throw new Error("TEMPLATE_INVALID");
  zip.file("word/document.xml", edit(await doc.async("string")));
  return zip.generateAsync({ type: "nodebuffer", compression: "DEFLATE" });
}
