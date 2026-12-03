// Chuyển dữ liệu phiếu từ DB sang dữ liệu điền mẫu Excel (tách riêng để test được).
import { readFile } from "node:fs/promises";
import path from "node:path";
import { cumulativeRatio } from "@/lib/domain/steel";
import { vi } from "@/lib/i18n/vi";
import type { ExportRequest } from "./fill-template";
import { parseTemplateMap, type TemplateMap } from "./template-map";

// Cấu hình: thư mục mẫu và tên file cấu hình ô theo loại phiếu
export const TEMPLATE_DIR = path.join(process.cwd(), "templates", "excel");
export const MAP_FILE: Record<string, string> = { steel: "thep.map.json", other: "khac.map.json" };

export async function loadTemplate(formType: string): Promise<{ map: TemplateMap; bytes: Uint8Array }> {
  const map = parseTemplateMap(JSON.parse(await readFile(path.join(TEMPLATE_DIR, MAP_FILE[formType]), "utf8")));
  return { map, bytes: new Uint8Array(await readFile(path.join(TEMPLATE_DIR, map.file))) };
}

type Num = number | null;
export interface DbLine {
  line_no: number; name: string; unit: string; qty_requested: Num; qty_approved: Num; spec_text: string; purpose: string;
  needed_date: string | null; design_qty_t: Num; bar_length_m: Num; unit_weight: Num; prev_pcs: Num; prev_kg: Num; prev_qty?: Num;
  stock_pcs: Num; stock_kg: Num; kg_requested: Num;
}
export interface DbRequest {
  request_no: string | null; request_date: string; round_label: string; requester_name: string; requester_position: string;
  delivery_place: string; receiver_name: string; debit_company_text: string;
  companies: { name: string } | null; work_items: { name: string } | null; request_lines: DbLine[];
}

export function toExportRequest(r: DbRequest, signatures: Record<string, string>, keys: string[]): ExportRequest {
  const company = r.companies?.name ?? "";
  // mọi ô chữ ký trong mẫu đều được ghi (chưa ký → để trống) để không lộ tên mẫu
  const sig = Object.fromEntries(keys.map((k) => [k, signatures[k] ?? ""]));
  sig.requester = r.requester_name;
  return {
    requestNo: r.request_no ?? "",
    requestDate: r.request_date,
    roundLabel: r.round_label,
    companyName: company,
    projectName: vi.app.project.replace(/^Dự án /, ""),
    requesterName: r.requester_name,
    requesterPosition: r.requester_position,
    workItemName: r.work_items?.name ?? "",
    deliveryPlace: r.delivery_place,
    receiverName: r.receiver_name,
    debitCompany: r.debit_company_text || company,
    signatures: sig,
    lines: [...r.request_lines]
      .sort((a, b) => a.line_no - b.line_no)
      .map((l) => ({
        name: l.name,
        unit: l.unit,
        qtyRequested: l.qty_requested ?? 0,
        qtyApproved: l.qty_approved,
        specText: l.spec_text,
        purpose: l.purpose,
        neededDate: l.needed_date,
        designQtyT: l.design_qty_t,
        barLengthM: l.bar_length_m,
        unitWeight: l.unit_weight,
        prevPcs: l.prev_pcs,
        prevKg: l.prev_kg,
        prevQty: l.prev_qty ?? null,
        cumQty: l.prev_qty == null ? null : l.prev_qty + (l.qty_requested ?? 0),
        stockPcs: l.stock_pcs,
        stockKg: l.stock_kg,
        ratio: cumulativeRatio((l.prev_kg ?? 0) + (l.kg_requested ?? 0), l.design_qty_t),
      })),
  };
}

export const exportFileName = (requestNo: string, date: string) =>
  `PDN_${requestNo.replace(/[\\/:*?"<>|\s]+/g, "-")}_${date.replaceAll("-", "")}.xlsx`;
