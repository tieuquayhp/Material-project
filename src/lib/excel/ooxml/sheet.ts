// Thao tác trên một worksheet: ghi ô, tách shared formula, chèn dòng.
import type { Document, Element } from "@xmldom/xmldom";
import { NS, type XlsxPackage } from "./package";
import { addr, numToCol, parseAddr, shiftFormulaRows, shiftRange, translateFormula } from "./refs";

export type CellValue = string | number | Date | null;

const EXCEL_EPOCH = Date.UTC(1899, 11, 30);
/** Ngày → số serial Excel (bỏ phần giờ). */
export function dateToSerial(d: Date): number {
  return Math.round((Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()) - EXCEL_EPOCH) / 86400000);
}

const children = (el: Element, local: string) =>
  Array.from(el.childNodes).filter((n): n is Element => n.nodeType === 1 && (n as Element).localName === local);

export class Worksheet {
  private doc!: Document;
  private sheetData!: Element;
  private sharedStrings: string[] = [];
  private sheetIndex = 0;

  private constructor(
    private pkg: XlsxPackage,
    public readonly path: string,
    public readonly name: string,
  ) {}

  static async open(pkg: XlsxPackage, sheetName: string): Promise<Worksheet> {
    const ws = new Worksheet(pkg, await pkg.sheetPath(sheetName), sheetName);
    ws.doc = await pkg.xml(ws.path);
    ws.sheetData = ws.doc.getElementsByTagNameNS(NS.main, "sheetData")[0];
    const wb = await pkg.xml("xl/workbook.xml");
    ws.sheetIndex = Array.from(wb.getElementsByTagNameNS(NS.main, "sheet")).findIndex(
      (s) => s.getAttribute("name") === sheetName,
    );
    if (pkg.has("xl/sharedStrings.xml")) {
      const sst = await pkg.xml("xl/sharedStrings.xml");
      ws.sharedStrings = Array.from(sst.getElementsByTagNameNS(NS.main, "si")).map((si) =>
        Array.from(si.getElementsByTagNameNS(NS.main, "t"))
          .map((t) => t.textContent ?? "")
          .join(""),
      );
    }
    ws.unshareFormulas();
    pkg.touch(ws.path, ws.doc);
    return ws;
  }

  // ---------- dòng & ô ----------

  private rows(): Element[] {
    return children(this.sheetData, "row");
  }

  private row(r: number, create = false): Element | null {
    for (const el of this.rows()) {
      const n = Number(el.getAttribute("r"));
      if (n === r) return el;
      if (n > r) {
        if (!create) return null;
        const nr = this.doc.createElementNS(NS.main, "row");
        nr.setAttribute("r", String(r));
        this.sheetData.insertBefore(nr, el);
        return nr;
      }
    }
    if (!create) return null;
    const nr = this.doc.createElementNS(NS.main, "row");
    nr.setAttribute("r", String(r));
    this.sheetData.appendChild(nr);
    return nr;
  }

  private cell(a: string, create = false): Element | null {
    const { col, row } = parseAddr(a);
    const rowEl = this.row(row, create);
    if (!rowEl) return null;
    for (const c of children(rowEl, "c")) {
      const cc = parseAddr(c.getAttribute("r")!).col;
      if (cc === col) return c;
      if (cc > col) {
        if (!create) return null;
        const nc = this.newCell(a, rowEl);
        rowEl.insertBefore(nc, c);
        return nc;
      }
    }
    if (!create) return null;
    const nc = this.newCell(a, rowEl);
    rowEl.appendChild(nc);
    return nc;
  }

  private newCell(a: string, rowEl: Element): Element {
    const c = this.doc.createElementNS(NS.main, "c");
    c.setAttribute("r", a);
    // ô mới lấy style của dòng (nếu dòng có customFormat) để không mất định dạng
    if (rowEl.getAttribute("customFormat") === "1" && rowEl.getAttribute("s")) c.setAttribute("s", rowEl.getAttribute("s")!);
    return c;
  }

  hasFormula(a: string): boolean {
    const c = this.cell(a);
    return !!c && children(c, "f").length > 0;
  }

  getFormula(a: string): string | null {
    const c = this.cell(a);
    const f = c && children(c, "f")[0];
    return f ? (f.textContent ?? "") : null;
  }

  getValue(a: string): string | number | null {
    const c = this.cell(a);
    if (!c) return null;
    const t = c.getAttribute("t");
    if (t === "inlineStr") return c.getElementsByTagNameNS(NS.main, "t")[0]?.textContent ?? "";
    const v = children(c, "v")[0]?.textContent;
    if (v == null) return null;
    if (t === "s") return this.sharedStrings[Number(v)] ?? "";
    if (t === "str" || t === "e") return v;
    return Number(v);
  }

  /** Ghi giá trị; giữ nguyên style `s`. Không cho ghi đè ô công thức trừ khi force. */
  setValue(a: string, value: CellValue, opts: { force?: boolean } = {}) {
    const c = this.cell(a, true)!;
    if (!opts.force && children(c, "f").length) throw new Error(`Ô ${a} có công thức trong mẫu, không ghi đè`);
    for (const ch of Array.from(c.childNodes)) c.removeChild(ch);
    c.removeAttribute("t");
    if (value == null || value === "") return;
    if (value instanceof Date) value = dateToSerial(value);
    if (typeof value === "number") {
      const v = this.doc.createElementNS(NS.main, "v");
      v.appendChild(this.doc.createTextNode(String(value)));
      c.appendChild(v);
    } else {
      c.setAttribute("t", "inlineStr");
      const is = this.doc.createElementNS(NS.main, "is");
      const t = this.doc.createElementNS(NS.main, "t");
      t.setAttribute("xml:space", "preserve");
      t.appendChild(this.doc.createTextNode(value));
      is.appendChild(t);
      c.appendChild(is);
    }
  }

  setFormula(a: string, formula: string) {
    const c = this.cell(a, true)!;
    for (const ch of Array.from(c.childNodes)) c.removeChild(ch);
    c.removeAttribute("t");
    const f = this.doc.createElementNS(NS.main, "f");
    f.appendChild(this.doc.createTextNode(formula.replace(/^=/, "")));
    c.appendChild(f);
  }

  // ---------- shared formula ----------

  /** Chuyển shared formula thành công thức thường để có thể chèn/sao chép dòng an toàn. */
  private unshareFormulas() {
    const masters = new Map<string, { f: string; col: number; row: number }>();
    const all = Array.from(this.sheetData.getElementsByTagNameNS(NS.main, "f"));
    for (const f of all) {
      if (f.getAttribute("t") === "shared" && f.getAttribute("ref") && f.textContent) {
        const { col, row } = parseAddr((f.parentNode as Element).getAttribute("r")!);
        masters.set(f.getAttribute("si")!, { f: f.textContent, col, row });
      }
    }
    for (const f of all) {
      if (f.getAttribute("t") !== "shared") continue;
      const m = masters.get(f.getAttribute("si")!);
      const here = parseAddr((f.parentNode as Element).getAttribute("r")!);
      const text = m ? translateFormula(m.f, here.row - m.row, here.col - m.col) : (f.textContent ?? "");
      f.removeAttribute("t");
      f.removeAttribute("ref");
      f.removeAttribute("si");
      while (f.firstChild) f.removeChild(f.firstChild);
      f.appendChild(this.doc.createTextNode(text));
    }
  }

  // ---------- ô gộp ----------

  private mergeEls(): Element[] {
    return Array.from(this.doc.getElementsByTagNameNS(NS.main, "mergeCell"));
  }

  merges(): string[] {
    return this.mergeEls().map((m) => m.getAttribute("ref")!);
  }

  addMerge(ref: string) {
    const mc = this.doc.getElementsByTagNameNS(NS.main, "mergeCells")[0];
    if (!mc) throw new Error("Mẫu không có mergeCells");
    const m = this.doc.createElementNS(NS.main, "mergeCell");
    m.setAttribute("ref", ref);
    mc.appendChild(m);
    mc.setAttribute("count", String(this.mergeEls().length));
  }

  removeMerge(ref: string) {
    for (const m of this.mergeEls()) if (m.getAttribute("ref") === ref) m.parentNode!.removeChild(m);
    const mc = this.doc.getElementsByTagNameNS(NS.main, "mergeCells")[0];
    mc?.setAttribute("count", String(this.mergeEls().length));
  }

  // ---------- chèn dòng ----------

  /**
   * Chèn n dòng trước dòng `at`, sao chép định dạng + công thức của dòng `templateRow`.
   * Dịch: dòng/ô, công thức toàn sheet, ô gộp (vùng bao qua `at` được kéo dài), dimension,
   * conditional formatting, data validation, vùng in & tiêu đề in, anchor của drawing.
   * Ô gộp nằm gọn trong `templateRow` (vd G16:H16) được tạo lại cho dòng mới.
   */
  async insertRows(at: number, n: number, templateRow: number) {
    if (n <= 0) return;
    const tpl = this.row(templateRow);
    if (!tpl) throw new Error(`Không có dòng mẫu ${templateRow}`);
    const tplClone = tpl.cloneNode(true) as Element;
    const tplRowMerges = this.merges().filter((r) => {
      const [a, b] = r.split(":");
      return b && parseAddr(a).row === templateRow && parseAddr(b).row === templateRow;
    });

    // 1. dịch dòng và ô
    for (const rowEl of this.rows().reverse()) {
      const r = Number(rowEl.getAttribute("r"));
      if (r < at) break;
      rowEl.setAttribute("r", String(r + n));
      for (const c of children(rowEl, "c")) {
        const p = parseAddr(c.getAttribute("r")!);
        c.setAttribute("r", addr(p.col, p.row + n));
      }
    }
    // 2. công thức toàn sheet
    for (const f of Array.from(this.sheetData.getElementsByTagNameNS(NS.main, "f")))
      if (f.textContent) {
        const t = shiftFormulaRows(f.textContent, at, n);
        if (t !== f.textContent) {
          while (f.firstChild) f.removeChild(f.firstChild);
          f.appendChild(this.doc.createTextNode(t));
        }
      }
    // 3. ô gộp, dimension, CF, DV
    for (const m of this.mergeEls()) m.setAttribute("ref", shiftRange(m.getAttribute("ref")!, at, n));
    for (const tag of ["dimension"]) {
      const el = this.doc.getElementsByTagNameNS(NS.main, tag)[0];
      if (el) el.setAttribute("ref", shiftRange(el.getAttribute("ref")!, at, n));
    }
    for (const tag of ["conditionalFormatting", "dataValidation"])
      for (const el of Array.from(this.doc.getElementsByTagNameNS(NS.main, tag)))
        if (el.getAttribute("sqref")) el.setAttribute("sqref", shiftRange(el.getAttribute("sqref")!, at, n));
    for (const br of Array.from(this.doc.getElementsByTagNameNS(NS.main, "brk"))) {
      const id = Number(br.getAttribute("id"));
      if ((br.parentNode as Element).localName === "rowBreaks" && id >= at - 1) br.setAttribute("id", String(id + n));
    }

    // 4. tạo dòng mới từ dòng mẫu
    const before = this.row(at + n);
    for (let i = 0; i < n; i++) {
      const r = at + i;
      const nr = tplClone.cloneNode(true) as Element;
      nr.setAttribute("r", String(r));
      for (const c of children(nr, "c")) {
        const p = parseAddr(c.getAttribute("r")!);
        c.setAttribute("r", addr(p.col, r));
        const f = children(c, "f")[0];
        if (f) {
          const t = translateFormula(f.textContent ?? "", r - templateRow, 0);
          while (f.firstChild) f.removeChild(f.firstChild);
          f.appendChild(this.doc.createTextNode(t));
          for (const v of children(c, "v")) c.removeChild(v);
          c.removeAttribute("t");
        } else {
          for (const ch of Array.from(c.childNodes)) c.removeChild(ch);
          c.removeAttribute("t");
        }
      }
      if (before) this.sheetData.insertBefore(nr, before);
      else this.sheetData.appendChild(nr);
      for (const m of tplRowMerges) {
        const [a, b] = m.split(":");
        this.addMerge(`${numToCol(parseAddr(a).col)}${r}:${numToCol(parseAddr(b).col)}${r}`);
      }
    }

    await this.shiftWorkbookNames(at, n);
    await this.shiftDrawings(at, n);
  }

  private async shiftWorkbookNames(at: number, n: number) {
    const wb = await this.pkg.xml("xl/workbook.xml");
    const quoted = `'${this.name.replace(/'/g, "''")}'!`;
    for (const dn of Array.from(wb.getElementsByTagNameNS(NS.main, "definedName"))) {
      const local = dn.getAttribute("localSheetId");
      const txt = dn.textContent ?? "";
      if (local !== String(this.sheetIndex) && !txt.includes(quoted) && !txt.includes(`${this.name}!`)) continue;
      if (!/^_xlnm\.(Print_Area|Print_Titles)$/.test(dn.getAttribute("name") ?? "")) continue;
      const out = txt.replace(/!(\$?[A-Z]{0,3}\$?\d+(?::\$?[A-Z]{0,3}\$?\d+)?)/g, (_m, rng: string) => `!${shiftRange(rng, at, n)}`);
      if (out !== txt) {
        while (dn.firstChild) dn.removeChild(dn.firstChild);
        dn.appendChild(wb.createTextNode(out));
      }
    }
    this.pkg.touch("xl/workbook.xml", wb);
  }

  /** Dịch anchor của shape/ảnh (xdr:from/xdr:to, chỉ số dòng 0-based). */
  private async shiftDrawings(at: number, n: number) {
    for (const rel of await this.pkg.sheetRels(this.path)) {
      if (rel.type === "drawing" && this.pkg.has(rel.path)) {
        const d = await this.pkg.xml(rel.path);
        let changed = false;
        for (const tag of ["from", "to"])
          for (const el of Array.from(d.getElementsByTagNameNS(NS.xdr, tag))) {
            const rowEl = Array.from(el.childNodes).find((x) => (x as Element).localName === "row") as Element | undefined;
            const r0 = Number(rowEl?.textContent);
            if (rowEl && r0 >= at - 1) {
              rowEl.textContent = String(r0 + n);
              changed = true;
            }
          }
        if (changed) this.pkg.touch(rel.path, d);
      }
      if (rel.type === "comments" && this.pkg.has(rel.path)) {
        const d = await this.pkg.xml(rel.path);
        for (const c of Array.from(d.getElementsByTagNameNS(NS.main, "comment")))
          c.setAttribute("ref", shiftRange(c.getAttribute("ref")!, at, n));
        this.pkg.touch(rel.path, d);
      }
      if (rel.type === "vmlDrawing" && this.pkg.has(rel.path)) {
        // VML của comment: <x:Row>0-based</x:Row> và <x:Anchor>col,off,row,off,...</x:Anchor>
        const f = this.pkg.zip.file(rel.path)!;
        let s = await f.async("string");
        s = s.replace(/<x:Row>(\d+)<\/x:Row>/g, (m, r) => (Number(r) >= at - 1 ? `<x:Row>${Number(r) + n}</x:Row>` : m));
        s = s.replace(/<x:Anchor>([^<]+)<\/x:Anchor>/g, (_m, a: string) => {
          const p = a.split(",").map((x) => x.trim());
          for (const i of [2, 6]) if (Number(p[i]) >= at - 1) p[i] = String(Number(p[i]) + n);
          return `<x:Anchor>${p.join(", ")}</x:Anchor>`;
        });
        this.pkg.zip.file(rel.path, s);
      }
    }
  }
}
