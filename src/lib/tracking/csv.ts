/** Đọc CSV theo RFC 4180: bỏ BOM, ô trong ngoặc kép có thể chứa dấu phẩy, xuống dòng và "" (một dấu "). */
export function parseCsv(text: string): string[][] {
  const s = text.charCodeAt(0) === 0xfeff ? text.slice(1) : text;
  const rows: string[][] = [];
  let row: string[] = [];
  let cell = "";
  let quoted = false;
  let i = 0;
  const pushRow = () => {
    row.push(cell);
    // bỏ dòng trống hoàn toàn (thường là dòng cuối file)
    if (!(row.length === 1 && row[0] === "")) rows.push(row);
    row = [];
    cell = "";
  };
  while (i < s.length) {
    const c = s[i];
    if (quoted) {
      if (c === '"') {
        if (s[i + 1] === '"') {
          cell += '"';
          i += 2;
          continue;
        }
        quoted = false;
      } else cell += c;
      i++;
      continue;
    }
    if (c === '"' && cell === "") quoted = true;
    else if (c === ",") {
      row.push(cell);
      cell = "";
    } else if (c === "\r") {
      if (s[i + 1] === "\n") i++;
      pushRow();
    } else if (c === "\n") pushRow();
    else cell += c;
    i++;
  }
  if (cell !== "" || row.length) pushRow();
  return rows;
}

/** CSV → danh sách bản ghi theo tiêu đề (tên cột đã trim, chữ thường) */
export function csvRecords(text: string): { header: string[]; records: Record<string, string>[] } {
  const rows = parseCsv(text);
  const header = (rows[0] ?? []).map((h) => h.trim().toLowerCase());
  const records = rows.slice(1).map((r) => Object.fromEntries(header.map((h, j) => [h, (r[j] ?? "").trim()])));
  return { header, records };
}
