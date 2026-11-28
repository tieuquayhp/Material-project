import { describe, expect, it } from "vitest";
import { exportFileName, loadTemplate, toExportRequest, type DbRequest } from "@/lib/excel/export-request";
import { fillTemplate } from "@/lib/excel/fill-template";

const base: DbRequest = {
  request_no: "128/TV", request_date: "2026-11-20", round_label: "Lần 3 - Tháng 11/2026", requester_name: "Nguyễn Văn A",
  requester_position: "Cán bộ vật tư", delivery_place: "Kho Long Phú", receiver_name: "Trần B", debit_company_text: "",
  companies: { name: "Tư vấn" }, work_items: { name: "Power House" },
  request_lines: [
    { line_no: 2, name: "Thép D12", unit: "cây", qty_requested: 10, qty_approved: 8, spec_text: "CB400", purpose: "Móng", needed_date: "2026-11-25",
      design_qty_t: 2, bar_length_m: 11.7, unit_weight: 0.888, prev_pcs: 5, prev_kg: 52, stock_pcs: null, stock_kg: null, kg_requested: 104 },
    { line_no: 1, name: "Thép D10", unit: "cây", qty_requested: 20, qty_approved: null, spec_text: "CB300", purpose: "Móng", needed_date: null,
      design_qty_t: null, bar_length_m: 11.7, unit_weight: 0.617, prev_pcs: null, prev_kg: null, stock_pcs: null, stock_kg: null, kg_requested: 144 },
  ],
};

describe("toExportRequest", () => {
  it("sắp dòng theo STT, điền chữ ký trống cho bước chưa ký, công ty báo nợ mặc định", () => {
    const x = toExportRequest(base, { chi_huy_truong: "Lê C" }, ["bdh_vat_tu", "chi_huy_truong", "requester"]);
    expect(x.lines.map((l) => l.name)).toEqual(["Thép D10", "Thép D12"]);
    expect(x.signatures).toEqual({ bdh_vat_tu: "", chi_huy_truong: "Lê C", requester: "Nguyễn Văn A" });
    expect(x.debitCompany).toBe("Tư vấn");
    expect(x.lines[1].ratio).toBeCloseTo(156 / 2000);
    expect(x.lines[0].ratio).toBeNull();
  });

  it("tên file an toàn", () => {
    expect(exportFileName("128/TV", "2026-11-20")).toBe("PDN_128-TV_20261120.xlsx");
  });

  it("xuất được cả 2 mẫu", async () => {
    for (const t of ["steel", "other"]) {
      const { map, bytes } = await loadTemplate(t);
      const out = await fillTemplate(bytes, map, toExportRequest(base, {}, Object.keys(map.signatures)));
      expect(out.byteLength).toBeGreaterThan(1000);
    }
  });
});
