import { NextResponse } from "next/server";
import ExcelJS from "exceljs";
import { supabaseServer } from "@/lib/supabase/server";
import { vi } from "@/lib/i18n/vi";

export const runtime = "nodejs";

const err = (status: number, code: keyof typeof vi.errors) => NextResponse.json({ code, message: vi.errors[code] }, { status });
const toDate = (s: string | null) => (s ? new Date(`${s}T00:00:00Z`) : null);
const MAX = 5000;

type Row = {
  id: string;
  request_no: string | null;
  request_date: string;
  status: keyof typeof vi.status;
  expected_date: string | null;
  delivered_date: string | null;
  companies: { name: string } | null;
  work_items: { name: string } | null;
  request_lines: { name: string }[];
};

// Xuất danh sách phiếu đề nghị theo cùng bộ lọc với trang /phieu (file mới, không dùng mẫu)
export async function GET(req: Request) {
  const sb = await supabaseServer();
  const { data: auth } = await sb.auth.getUser();
  if (!auth.user) return err(401, "NOT_ALLOWED");
  const sp = Object.fromEntries(new URL(req.url).searchParams.entries());
  const q = (sp.q ?? "").trim();

  const pdnEmbed = sp.pdn === "co" ? ", pdn:attachments!inner(id)" : sp.pdn === "chua" ? ", pdn:attachments(id)" : "";
  let query = sb
    .from("requests")
    .select(
      `id, request_no, request_date, status, expected_date, delivered_date, companies(name), work_items(name), request_lines(name)${pdnEmbed}`,
    )
    .order("request_date", { ascending: true })
    .order("request_no_seq", { ascending: true })
    .limit(MAX);
  if (sp.cty) query = query.eq("company_id", sp.cty);
  if (sp.status) query = query.eq("status", sp.status);
  if (sp.loai) query = query.eq("form_type", sp.loai);
  if (sp.hm) query = query.eq("work_item_id", sp.hm);
  if (sp.thang && /^\d{4}-\d{2}$/.test(sp.thang)) {
    const [y, m] = sp.thang.split("-").map(Number);
    const end = new Date(Date.UTC(y, m, 1)).toISOString().slice(0, 10);
    query = query.gte("request_date", `${sp.thang}-01`).lt("request_date", end);
  }
  if (pdnEmbed) query = query.eq("pdn.slot", "pdn").is("pdn.removed_at", null);
  if (sp.pdn === "chua") query = query.is("pdn", null);
  if (q) {
    const { data: hits } = await sb.from("request_lines").select("request_id").ilike("name", `%${q}%`).limit(500);
    const ids = Array.from(new Set((hits ?? []).map((h) => h.request_id)));
    const esc = q.replace(/[,()]/g, " ");
    query = query.or(
      [`request_no.ilike.%${esc}%`, `legacy_no.ilike.%${esc}%`, `note.ilike.%${esc}%`, ids.length ? `id.in.(${ids.join(",")})` : ""]
        .filter(Boolean)
        .join(","),
    );
  }
  const { data, error } = await query;
  if (error) return err(error.code === "42501" ? 403 : 500, error.code === "42501" ? "NOT_ALLOWED" : "UNKNOWN");
  const rows = (data ?? []) as unknown as Row[];
  const { data: pdn } = rows.length
    ? await sb.from("request_pdn_files").select("request_id, n").in("request_id", rows.map((r) => r.id))
    : { data: [] };
  const nPdn = new Map((pdn ?? []).map((x) => [x.request_id as string, x.n as number]));

  const wb = new ExcelJS.Workbook();
  const ws = wb.addWorksheet("Phiếu đề nghị", { views: [{ state: "frozen", ySplit: 3 }] });
  const cols = [
    { header: "STT", key: "tt", width: 6 },
    { header: "Số phiếu", key: "so", width: 14 },
    { header: "Ngày đề nghị", key: "ngay", width: 13, date: true },
    { header: "Công ty", key: "cty", width: 18 },
    { header: "Hạng mục", key: "hm", width: 28 },
    { header: "Vật tư đề nghị", key: "vt", width: 60 },
    { header: "Ngày dự kiến", key: "dk", width: 13, date: true },
    { header: "Ngày giao", key: "giao", width: 13, date: true },
    { header: "Trạng thái", key: "st", width: 16 },
    { header: "Số file phiếu", key: "file", width: 10 },
  ];
  ws.columns = cols.map((c) => ({ key: c.key, width: c.width }));
  ws.mergeCells(1, 1, 1, cols.length);
  const title = ws.getCell(1, 1);
  title.value = "DANH SÁCH PHIẾU ĐỀ NGHỊ";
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
  rows.forEach((r, i) => {
    const row = ws.addRow({
      tt: i + 1,
      so: r.request_no ?? "",
      ngay: toDate(r.request_date),
      cty: r.companies?.name ?? "",
      hm: r.work_items?.name ?? "",
      vt: r.request_lines.map((l) => l.name).join(", "),
      dk: toDate(r.expected_date),
      giao: toDate(r.delivered_date),
      st: vi.status[r.status] ?? r.status,
      file: nPdn.get(r.id) ?? 0,
    });
    cols.forEach((c, k) => {
      const cell = row.getCell(k + 1);
      if (c.date) cell.numFmt = "dd/mm/yyyy";
      if (c.key === "vt") cell.alignment = { wrapText: true, vertical: "top" };
    });
  });
  ws.autoFilter = { from: { row: 3, column: 1 }, to: { row: 3, column: cols.length } };

  const buf = await wb.xlsx.writeBuffer();
  const day = new Date().toISOString().slice(0, 10);
  return new NextResponse(buf as ArrayBuffer, {
    headers: {
      "Content-Type": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
      "Content-Disposition": `attachment; filename="Phieu-de-nghi-${day}.xlsx"`,
    },
  });
}
