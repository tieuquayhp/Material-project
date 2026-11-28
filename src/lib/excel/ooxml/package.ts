// Mở gói .xlsx, sửa đúng các phần cần thiết, giữ nguyên mọi phần khác (research R1).
import JSZip from "jszip";
import { DOMParser, XMLSerializer, type Document } from "@xmldom/xmldom";

export const NS = {
  main: "http://schemas.openxmlformats.org/spreadsheetml/2006/main",
  rel: "http://schemas.openxmlformats.org/officeDocument/2006/relationships",
  pkgRel: "http://schemas.openxmlformats.org/package/2006/relationships",
  ct: "http://schemas.openxmlformats.org/package/2006/content-types",
  xdr: "http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing",
};

export class TemplateError extends Error {
  constructor(
    public code: "TEMPLATE_NOT_FOUND" | "TEMPLATE_SHEET_NOT_FOUND" | "TEMPLATE_INVALID",
    message: string,
  ) {
    super(message);
  }
}

export class XlsxPackage {
  private docs = new Map<string, Document>();

  private constructor(public zip: JSZip) {}

  static async load(data: ArrayBuffer | Uint8Array | Buffer): Promise<XlsxPackage> {
    let zip: JSZip;
    try {
      zip = await JSZip.loadAsync(data);
    } catch {
      throw new TemplateError("TEMPLATE_INVALID", "Không mở được file mẫu (.xlsx bị hỏng?)");
    }
    if (!zip.file("xl/workbook.xml")) throw new TemplateError("TEMPLATE_INVALID", "Thiếu xl/workbook.xml");
    return new XlsxPackage(zip);
  }

  has(path: string) {
    return this.zip.file(path) != null;
  }

  async xml(path: string): Promise<Document> {
    const cached = this.docs.get(path);
    if (cached) return cached;
    const f = this.zip.file(path);
    if (!f) throw new TemplateError("TEMPLATE_INVALID", `Thiếu phần ${path}`);
    const doc = new DOMParser().parseFromString(await f.async("string"), "text/xml");
    this.docs.set(path, doc);
    return doc;
  }

  /** Đánh dấu phần XML đã sửa; chỉ các phần này được ghi lại khi lưu. */
  touch(path: string, doc: Document) {
    this.docs.set(path, doc);
    this.dirty.add(path);
  }
  private dirty = new Set<string>();

  /** Đường dẫn file sheet theo tên sheet. */
  async sheetPath(sheetName: string): Promise<string> {
    const wb = await this.xml("xl/workbook.xml");
    const sheets = Array.from(wb.getElementsByTagNameNS(NS.main, "sheet"));
    const sheet = sheets.find((s) => s.getAttribute("name") === sheetName);
    if (!sheet) {
      const names = sheets.map((s) => s.getAttribute("name")).join(", ");
      throw new TemplateError("TEMPLATE_SHEET_NOT_FOUND", `Không có sheet "${sheetName}" (có: ${names})`);
    }
    const rid = sheet.getAttributeNS(NS.rel, "id");
    const rels = await this.xml("xl/_rels/workbook.xml.rels");
    const rel = Array.from(rels.getElementsByTagNameNS(NS.pkgRel, "Relationship")).find(
      (r) => r.getAttribute("Id") === rid,
    );
    if (!rel) throw new TemplateError("TEMPLATE_INVALID", `Không tìm thấy quan hệ ${rid}`);
    const target = rel.getAttribute("Target")!;
    return target.startsWith("/") ? target.slice(1) : `xl/${target}`;
  }

  /** Đường dẫn các phần liên quan của sheet (drawing, comments, vml). */
  async sheetRels(sheetPath: string): Promise<{ type: string; path: string }[]> {
    const dir = sheetPath.slice(0, sheetPath.lastIndexOf("/"));
    const relPath = `${dir}/_rels/${sheetPath.slice(dir.length + 1)}.rels`;
    if (!this.has(relPath)) return [];
    const rels = await this.xml(relPath);
    return Array.from(rels.getElementsByTagNameNS(NS.pkgRel, "Relationship")).map((r) => {
      const t = r.getAttribute("Target")!;
      const path = t.startsWith("/") ? t.slice(1) : normalize(`${dir}/${t}`);
      return { type: r.getAttribute("Type")!.split("/").pop()!, path };
    });
  }

  /** Buộc Excel tính lại công thức khi mở; bỏ calcChain vì vị trí ô đã đổi. */
  private async forceRecalc() {
    const wb = await this.xml("xl/workbook.xml");
    let calcPr = wb.getElementsByTagNameNS(NS.main, "calcPr")[0];
    if (!calcPr) {
      calcPr = wb.createElementNS(NS.main, "calcPr");
      wb.documentElement!.appendChild(calcPr);
    }
    calcPr.setAttribute("fullCalcOnLoad", "1");
    this.touch("xl/workbook.xml", wb);

    if (this.has("xl/calcChain.xml")) {
      this.zip.remove("xl/calcChain.xml");
      const rels = await this.xml("xl/_rels/workbook.xml.rels");
      for (const r of Array.from(rels.getElementsByTagNameNS(NS.pkgRel, "Relationship")))
        if (r.getAttribute("Target")?.endsWith("calcChain.xml")) r.parentNode!.removeChild(r);
      this.touch("xl/_rels/workbook.xml.rels", rels);
      const ct = await this.xml("[Content_Types].xml");
      for (const o of Array.from(ct.getElementsByTagNameNS(NS.ct, "Override")))
        if (o.getAttribute("PartName") === "/xl/calcChain.xml") o.parentNode!.removeChild(o);
      this.touch("[Content_Types].xml", ct);
    }
  }

  async save(): Promise<Uint8Array> {
    await this.forceRecalc();
    const ser = new XMLSerializer();
    for (const p of this.dirty) {
      let s = ser.serializeToString(this.docs.get(p)!);
      if (!s.startsWith("<?xml")) s = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\r\n${s}`;
      this.zip.file(p, s, { createFolders: false });
    }
    return this.zip.generateAsync({ type: "uint8array", compression: "DEFLATE" });
  }

  get touched(): ReadonlySet<string> {
    return this.dirty;
  }
}

function normalize(p: string): string {
  const out: string[] = [];
  for (const seg of p.split("/")) {
    if (seg === "..") out.pop();
    else if (seg !== ".") out.push(seg);
  }
  return out.join("/");
}
