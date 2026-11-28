import ExcelJS from "exceljs";

export type PoPrint = {
  dot: string;
  hd: string;
  loai: string;
  tg: string;
  dd: string;
  nn: string;
  sdt: string;
};
export type PoForExcel = {
  po_no: string;
  order_date: string;
  supplier: string;
  lines: { name: string; unit: string; qty: number; note: string }[];
};

/** Đơn đặt hàng theo mẫu "BDCC dat hang" của trang web cũ (A4 dọc, Times New Roman) */
export async function buildPurchaseOrderXlsx(o: PoForExcel, ex: PoPrint): Promise<Buffer> {
  const wb = new ExcelJS.Workbook();
  const ws = wb.addWorksheet("BDCC dat hang", {
    pageSetup: {
      paperSize: 9,
      orientation: "portrait",
      fitToPage: true,
      fitToWidth: 1,
      fitToHeight: 0,
      horizontalCentered: true,
      margins: { left: 0.59, right: 0.31, top: 0.59, bottom: 0.59, header: 0.31, footer: 0.31 },
    },
  });
  ws.columns = [
    { width: 6 },
    { width: 22.71 },
    { width: 13.57 },
    { width: 13.57 },
    { width: 13.57 },
    { width: 22.71 },
  ];
  const T = "Times New Roman";
  const thin = { style: "thin" as const };
  const BD = { top: thin, left: thin, bottom: thin, right: thin };
  const cell = (
    a: string,
    v: ExcelJS.CellValue,
    sz = 12,
    b = false,
    i = false,
    h: "left" | "center" | "right" = "left",
    wrap = false,
  ) => {
    const c = ws.getCell(a);
    if (v != null) c.value = v;
    c.font = { name: T, size: sz, bold: b, italic: i };
    c.alignment = { horizontal: h, vertical: "middle", wrapText: wrap };
    return c;
  };
  const p = o.order_date.split("-");
  ws.mergeCells("A1:C2");
  cell("A1", "TỔNG CÔNG TY \nXÂY DỰNG BẠCH ĐẰNG - CTCP", 12, true, false, "center", true);
  ws.mergeCells("D1:F1");
  cell("D1", "CỘNG HÒA XÃ HỘI CHỦ NGHĨA VIỆT NAM", 12, true, false, "center");
  ws.mergeCells("D2:F2");
  cell("D2", "Độc lập - Tự do - Hạnh phúc", 12, true, false, "center");
  ws.mergeCells("D3:F3");
  cell(
    "D3",
    p.length === 3 ? `Hải Phòng, ngày ${p[2]} tháng ${p[1]} năm ${p[0]}` : "Hải Phòng",
    12,
    false,
    true,
    "right",
  );
  ws.getRow(1).height = 19.5;
  ws.getRow(2).height = 17.25;
  ws.getRow(3).height = 24.95;
  ws.mergeCells("A4:F4");
  cell("A4", `ĐƠN ĐẶT HÀNG ĐỢT ${ex.dot || ""}`, 16, true, false, "center", true);
  ws.getRow(4).height = 33;
  ws.mergeCells("A5:F5");
  cell(
    "A5",
    ex.hd ? `“Phạm vi công việc theo hợp đồng nguyên tắc số: ${ex.hd}”` : null,
    12,
    true,
    false,
    "center",
  );
  ws.mergeCells("A7:F7");
  cell("A7", `Kính gửi: ${o.supplier}`, 12, true, false, "center");
  ws.getRow(7).height = 20.1;
  ws.mergeCells("A9:F9");
  cell(
    "A9",
    `Tổng công ty Xây dựng Bạch Đằng - CTCP đặt hàng ${ex.loai ? ex.loai + " " : ""}như sau:`,
    12,
    false,
    false,
    "left",
    true,
  );
  ws.getRow(9).height = 20.1;
  ws.mergeCells("B11:C11");
  for (const [a, t] of [
    ["A11", "STT"],
    ["B11", "Chủng loại, Quy cách"],
    ["D11", "ĐVT"],
    ["E11", "Khối lượng"],
    ["F11", "Ghi chú"],
  ])
    cell(a, t, 12, true, false, "center", true).border = BD;
  ws.getCell("C11").border = BD;
  ws.getRow(11).height = 27.6;
  let r = 12;
  o.lines.forEach((l, k) => {
    ws.mergeCells(`B${r}:C${r}`);
    const cs = [
      cell(`A${r}`, k + 1, 12, false, false, "center"),
      cell(`B${r}`, l.name, 12, false, false, "left", true),
      cell(`D${r}`, l.unit, 12, false, false, "center"),
      cell(`E${r}`, l.qty, 12, false, false, "center"),
      cell(`F${r}`, l.note, 12, false, false, "center", true),
      ws.getCell(`C${r}`),
    ];
    cs[3].numFmt = "#,##0.###";
    cs.forEach((c) => (c.border = BD));
    ws.getRow(r).height = Math.max(32.45, 16 * Math.max(1, Math.ceil(l.name.length / 28)) + 1);
    r++;
  });
  r++;
  const bl = [
    ex.tg && `- Thời gian giao hàng: ${ex.tg};`,
    ex.dd && `- Địa điểm giao hàng: ${ex.dd};`,
    ex.nn && `- Người nhận hàng: ${ex.nn};`,
    ex.sdt && `- Số điện thoại: ${ex.sdt};`,
    "- Khối lượng trên là tạm tính, khối lượng thực tế sẽ được xác nhận khi hàng về công trường;",
  ].filter(Boolean) as string[];
  for (const t of bl) {
    ws.mergeCells(`A${r}:F${r}`);
    cell(`A${r}`, t, 12, false, false, "left", true);
    ws.getRow(r).height = 20.1;
    r++;
  }
  ws.mergeCells(`A${r}:F${r}`);
  cell(`A${r}`, "Xin chân thành cảm ơn.");
  ws.getRow(r).height = 20.1;
  r++;
  ws.mergeCells(`A${r}:B${r}`);
  cell(`A${r}`, "Nơi nhận:", 11, true);
  ws.mergeCells(`C${r}:F${r}`);
  cell(`C${r}`, "TỔNG CÔNG TY XÂY DỰNG BẠCH ĐẰNG - CTCP", 12, true, false, "center");
  ws.getRow(r).height = 21.75;
  r++;
  cell(`A${r}`, "- Như kính gửi;", 10);
  ws.getRow(r).height = 15;
  r++;
  cell(`A${r}`, "- Lưu VP.", 10);
  ws.getRow(r).height = 15;
  ws.getCell("D2").border = { bottom: { style: "thin" } }; // gạch chân tiêu ngữ như mẫu
  return Buffer.from(await wb.xlsx.writeBuffer());
}

export const poFileName = (poNo: string, supplier: string) =>
  `Don dat hang ${poNo} - ${supplier}`.replace(/[\\/:*?"<>|]/g, "").trim() + ".xlsx";
