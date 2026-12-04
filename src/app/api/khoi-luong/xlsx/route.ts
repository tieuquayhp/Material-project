import { NextResponse } from "next/server";
import ExcelJS from "exceljs";
import { supabaseServer } from "@/lib/supabase/server";
import { FLAG_LABEL, loadVolume, materialKey, ownerRatio, parseVolumeFilter, suppliedByMaterial } from "@/lib/volume";
import { vi } from "@/lib/i18n/vi";

export const runtime = "nodejs";

const err = (status: number, code: keyof typeof vi.errors) => NextResponse.json({ code, message: vi.errors[code] }, { status });
const NUM = "#,##0.###";
const toDate = (s: string | null) => (s ? new Date(`${s}T00:00:00Z`) : null);

// Xuất bảng khối lượng theo cùng bộ lọc với trang /khoi-luong (file mới, không dùng mẫu)
export async function GET(req: Request) {
  const sb = await supabaseServer();
  const { data: auth } = await sb.auth.getUser();
  if (!auth.user) return err(401, "NOT_ALLOWED");
  const f = parseVolumeFilter(
    // giữ nhiều giá trị cùng khoá (ncc lặp lại)
    [...new URL(req.url).searchParams.keys()].reduce<Record<string, string | string[]>>((o, k) => {
      o[k] = new URL(req.url).searchParams.getAll(k);
      return o;
    }, {}),
  );
  const { rows, error } = await loadVolume(f);
  if (error) return err(error.code === "42501" ? 403 : 500, error.code === "42501" ? "NOT_ALLOWED" : "UNKNOWN");
  const period = !!(f.tu || f.den);

  const wb = new ExcelJS.Workbook();
  const ws = wb.addWorksheet("Khối lượng", { views: [{ state: "frozen", ySplit: 3 }] });
  const cols: { header: string; key: string; width: number; num?: boolean; date?: boolean; pct?: boolean }[] = [
    { header: "TT", key: "tt", width: 6 },
    { header: "Công ty", key: "cty", width: 8 },
    { header: "Mã NCC", key: "ma", width: 14 },
    { header: "Nhà cung cấp", key: "ncc", width: 36 },
    { header: "Vật tư", key: "vt", width: 40 },
    { header: "ĐVT", key: "dvt", width: 8 },
    ...(period ? [{ header: "KL trong kỳ", key: "ky", width: 14, num: true }] : []),
    { header: "Lũy kế đã cấp", key: "lk", width: 14, num: true },
    { header: "Giá trị báo nợ lũy kế", key: "gt", width: 20, num: true },
    { header: "Đợt cuối", key: "dot", width: 9 },
    { header: "Ngày đợt cuối", key: "ngay", width: 13, date: true },
    { header: "Đã đặt", key: "dat", width: 12, num: true },
    { header: "KL hợp đồng", key: "hd", width: 14, num: true },
    { header: "Còn lại", key: "con", width: 12, num: true },
    { header: "KL HĐ với CĐT", key: "cdt", width: 14, num: true },
    { header: "Tỉ lệ đã cấp / HĐ CĐT", key: "tl", width: 14, pct: true },
    { header: "Trạng thái", key: "tt2", width: 18 },
  ];
  ws.columns = cols.map((c) => ({ key: c.key, width: c.width }));
  ws.mergeCells(1, 1, 1, cols.length);
  const title = ws.getCell(1, 1);
  title.value =
    "BẢNG TỔNG HỢP KHỐI LƯỢNG VẬT TƯ" +
    (period ? ` (từ ${f.tu ? f.tu.split("-").reverse().join("/") : "…"} đến ${f.den ? f.den.split("-").reverse().join("/") : "…"})` : "");
  title.font = { bold: true, size: 14 };
  title.alignment = { horizontal: "center" };
  const head = ws.getRow(3);
  cols.forEach((c, i) => {
    const cell = head.getCell(i + 1);
    cell.value = c.header;
    cell.font = { bold: true };
    cell.alignment = { horizontal: "center", vertical: "middle", wrapText: true };
    cell.fill = { type: "pattern", pattern: "solid", fgColor: { argb: "FFE2E8F0" } };
  });
  head.height = 30;

  // nhóm theo NCC / vật tư: xếp các dòng cùng nhóm liền nhau
  const supBy = suppliedByMaterial(rows);
  const sorted = f.gr
    ? [...rows].sort((a, b) =>
        f.gr === "ncc"
          ? (a.supplier_name ?? "").localeCompare(b.supplier_name ?? "", "vi") || (a.item_name ?? "").localeCompare(b.item_name ?? "", "vi")
          : (a.item_name ?? "").localeCompare(b.item_name ?? "", "vi") || (a.supplier_name ?? "").localeCompare(b.supplier_name ?? "", "vi"),
      )
    : rows;
  sorted.forEach((r, i) => {
    const row = ws.addRow({
      tt: i + 1,
      cty: r.company_code,
      ma: r.ma_ncc ?? "",
      ncc: r.supplier_name ?? "",
      vt: r.item_name ?? "",
      dvt: r.unit,
      ky: r.qty_in_period,
      lk: r.qty_supplied_cum,
      gt: Math.round(r.amount_cum),
      dot: r.last_round,
      ngay: toDate(r.last_doc_date),
      dat: r.qty_ordered,
      hd: r.flag === "unlimited" ? "Không giới hạn" : r.qty_contract,
      con: r.qty_remaining,
      cdt: r.qty_owner,
      tl: ownerRatio(supBy.get(materialKey(r)) ?? 0, r.qty_owner),
      tt2: FLAG_LABEL[r.flag],
    });
    if (r.flag === "over") row.eachCell((c) => (c.font = { color: { argb: "FFB91C1C" } }));
  });
  cols.forEach((c, i) => {
    const col = ws.getColumn(i + 1);
    if (c.num) col.numFmt = NUM;
    if (c.date) col.numFmt = "dd/mm/yyyy";
    if (c.pct) col.numFmt = "0.0%";
  });
  const last = ws.rowCount;
  for (let r = 3; r <= last; r++)
    for (let c = 1; c <= cols.length; c++)
      ws.getCell(r, c).border = { top: { style: "thin" }, left: { style: "thin" }, bottom: { style: "thin" }, right: { style: "thin" } };
  ws.pageSetup = {
    orientation: "landscape",
    fitToPage: true,
    fitToWidth: 1,
    fitToHeight: 0,
    printTitlesRow: "3:3",
    margins: { left: 0.5, right: 0.5, top: 0.5, bottom: 0.5, header: 0.3, footer: 0.3 },
  };

  const buf = await wb.xlsx.writeBuffer();
  const d = new Date(Date.now() + 7 * 3600e3).toISOString().slice(0, 10).replace(/-/g, "");
  const name = `Khoi_luong_${d}.xlsx`;
  return new NextResponse(new Uint8Array(buf as ArrayBuffer), {
    headers: {
      "Content-Type": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
      "Content-Disposition": `attachment; filename="${name}"`,
      "Cache-Control": "no-store",
    },
  });
}
