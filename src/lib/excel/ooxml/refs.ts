// Tiện ích toạ độ ô và dịch tham chiếu trong công thức.

export function colToNum(col: string): number {
  let n = 0;
  for (const ch of col.toUpperCase()) n = n * 26 + (ch.charCodeAt(0) - 64);
  return n;
}

export function numToCol(n: number): string {
  let s = "";
  while (n > 0) {
    const m = (n - 1) % 26;
    s = String.fromCharCode(65 + m) + s;
    n = Math.floor((n - 1) / 26);
  }
  return s;
}

export function parseAddr(a: string): { col: number; row: number } {
  const m = /^\$?([A-Z]{1,3})\$?(\d+)$/.exec(a.toUpperCase());
  if (!m) throw new Error(`Địa chỉ ô không hợp lệ: ${a}`);
  return { col: colToNum(m[1]), row: Number(m[2]) };
}

export const addr = (col: number, row: number) => `${numToCol(col)}${row}`;

// Tham chiếu ô trong công thức: không đứng sau chữ/số/_/. (tránh tên sheet, tên hàm) và không theo sau bởi "(".
const REF_RE = /(?<![A-Za-z0-9_.!'])(\$?)([A-Z]{1,3})(\$?)(\d+)(?![\d(A-Za-z_])/g;

/** Áp dụng fn cho mọi tham chiếu ô ngoài chuỗi "..." trong công thức. */
function mapRefs(
  formula: string,
  fn: (colAbs: boolean, col: number, rowAbs: boolean, row: number) => string,
): string {
  return formula
    .split(/("(?:[^"]|"")*")/)
    .map((part, i) =>
      i % 2 === 1
        ? part
        : part.replace(REF_RE, (_m, ca: string, c: string, ra: string, r: string) =>
            fn(ca === "$", colToNum(c), ra === "$", Number(r)),
          ),
    )
    .join("");
}

const fmtRef = (colAbs: boolean, col: number, rowAbs: boolean, row: number) =>
  `${colAbs ? "$" : ""}${numToCol(col)}${rowAbs ? "$" : ""}${row}`;

/** Dịch công thức khi sao chép sang ô khác (chỉ phần tương đối), như Excel copy/paste. */
export function translateFormula(f: string, dRow: number, dCol: number): string {
  return mapRefs(f, (ca, c, ra, r) => fmtRef(ca, ca ? c : c + dCol, ra, ra ? r : r + dRow));
}

/** Dịch tham chiếu khi chèn n dòng tại dòng `at` (mọi tham chiếu dòng ≥ at, kể cả tuyệt đối). */
export function shiftFormulaRows(f: string, at: number, n: number): string {
  return mapRefs(f, (ca, c, ra, r) => fmtRef(ca, c, ra, r >= at ? r + n : r));
}

/** Dịch một vùng "A1:B5" hoặc ô "A1" khi chèn dòng: vùng bao qua `at` được kéo dài. */
export function shiftRange(range: string, at: number, n: number): string {
  return range
    .split(/\s+/)
    .filter(Boolean)
    .map((part) => {
      const [a, b] = part.split(":");
      const shift = (x: string) =>
        x.replace(/(\$?)(\d+)$/, (_m, d: string, r: string) => `${d}${Number(r) >= at ? Number(r) + n : r}`);
      return b ? `${shift(a)}:${shift(b)}` : shift(a);
    })
    .join(" ");
}
