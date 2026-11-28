// Xuất thử 1 phiếu mẫu theo từng mẫu Excel để xem trước (dữ liệu giả). Dùng: pnpm tsx scripts/sample-export.ts <thư mục ra>
import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fillTemplate } from "../src/lib/excel/fill-template";
import { loadTemplate, toExportRequest, type DbRequest } from "../src/lib/excel/export-request";

const OUT = process.argv[2] ?? "scripts/legacy/out/sample";
const base = (steel: boolean): DbRequest => ({
  request_no: steel ? "149/TV" : "150/TV", request_date: "2026-11-28", round_label: "Lần 1 - Tháng 12/2026",
  requester_name: "Nguyễn Văn A", requester_position: "Cán bộ vật tư", delivery_place: "Kho công trường Long Phú 1",
  receiver_name: "Trần Văn B", debit_company_text: "", companies: { name: "Tư vấn" }, work_items: { name: "Power House" },
  request_lines: (steel
    ? [["Thép D10", 11.7, 0.617], ["Thép D12", 11.7, 0.888], ["Thép D16", 11.7, 1.58]]
    : [["Dây điện 2x2.5", 0, 0], ["Ống gân D25", 0, 0], ["Bạt xanh", 0, 0]]
  ).map(([name, len, w], i) => ({
    line_no: i + 1, name: name as string, unit: steel ? "cây" : "m", qty_requested: 100 + i * 20, qty_approved: 90 + i * 20,
    spec_text: steel ? "CB400-V" : "Cadivi", purpose: "Thi công móng", needed_date: "2026-12-05",
    design_qty_t: steel ? 20 : null, bar_length_m: steel ? (len as number) : null, unit_weight: steel ? (w as number) : null,
    prev_pcs: steel ? 50 : null, prev_kg: steel ? 400 : null, stock_pcs: null, stock_kg: null, kg_requested: null,
  })),
});
(async () => {
  mkdirSync(OUT, { recursive: true });
  for (const t of ["steel", "other"] as const) {
    const { map, bytes } = await loadTemplate(t);
    const out = await fillTemplate(bytes, map, toExportRequest(base(t === "steel"), { chi_huy_truong: "Lê Văn C", bdh_vat_tu: "Phạm Văn D" }, Object.keys(map.signatures)));
    writeFileSync(path.join(OUT, `phieu-mau-${t === "steel" ? "thep" : "khac"}_updated.xlsx`), out);
  }
  console.log("Đã ghi vào", OUT);
})();
