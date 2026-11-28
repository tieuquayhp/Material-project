// Dựng 3 file Word thủ tục vào cổng LP1PP từ dữ liệu giấy, theo mẫu trong templates/word.
import type { GatePassDetail } from "@/lib/gate-pass-data";
import { renderDocx, repeat, repeatBody, fillText } from "./fill-docx";

export const GATE_DOCS = {
  "giay-phep": { file: "giay-phep-mang-vttb.docx", label: "Giấy phép mang VTTB vào dự án" },
  "visitor-request": { file: "visitor-request.docx", label: "Visitor request" },
  "safety-induction": { file: "visitor-safety-induction.docx", label: "Visitor site safety induction" },
} as const;
export type GateDocKey = keyof typeof GATE_DOCS;

const dmy = (iso: string) => iso.slice(0, 10).split("-").reverse().join("/");
const qty = (n: number | null) => (n == null ? "" : n.toLocaleString("vi-VN", { maximumFractionDigits: 3 }));
/** lái xe của xe cẩu: chỉ những người này cần Visitor request + Safety induction */
export const craneDrivers = (g: GatePassDetail) => g.gate_pass_vehicles.filter((v) => v.is_crane);

/** Số huấn luyện theo hướng dẫn: [YYYYmmDD].[EPC].[Subcon].[####], EPC/Subcon lấy từ "PTSC/BDCC" */
const inductionNo = (g: GatePassDetail, i: number, n: number) => {
  const [epc = "PTSC", sub = g.ctr_code] = g.contractor_name.split("/").map((x) => x.trim()).filter(Boolean);
  const seq = String(g.pass_seq ?? 0).padStart(4, "0");
  return `${g.bring_in_from.replaceAll("-", "")}.${epc}.${sub}.${seq}${n > 1 ? `-${i + 1}` : ""}`;
};

export async function buildGateDoc(key: GateDocKey, g: GatePassDetail): Promise<Buffer> {
  const vehicles = g.gate_pass_vehicles;
  const crane = craneDrivers(g);

  if (key === "giay-phep")
    return renderDocx(GATE_DOCS[key].file, (xml) => {
      // 1 xe: điền lái xe/CCCD/biển số; nhiều xe: để trống như mẫu, biển số từng xe nằm ở cột Ghi chú vật tư
      const one = vehicles.length === 1 ? vehicles[0] : null;
      xml = repeat(
        xml,
        "w:tr",
        "m",
        g.gate_pass_items.map((m, i) => ({
          no: i + 1, name: m.name, register: m.register_no, type: m.item_type, unit: m.unit, qty: qty(m.qty), remark: m.remark,
        })),
        4,
      );
      return fillText(xml, {
        pass_no: g.pass_no,
        request_date: dmy(g.request_date),
        contractor: g.contractor_name,
        transport: g.transport_means,
        package: g.package_name,
        requester: g.requester_name,
        position: g.requester_position,
        phone: g.requester_phone,
        driver: one?.driver_name ?? "",
        driver_id: one?.driver_id_number ?? "",
        plate: one?.plate_no ?? "",
        from: `${g.bring_in_time ? `${g.bring_in_time}, ` : ""}${dmy(g.bring_in_from)}`,
        to: dmy(g.bring_in_to),
        gate: g.gate,
      });
    });

  const company = (v: (typeof crane)[number]) => v.driver_company || g.suppliers?.name || "";
  if (key === "visitor-request")
    return renderDocx(GATE_DOCS[key].file, (xml) => {
      xml = repeat(
        xml,
        "w:tr",
        "p",
        crane.map((v, i) => ({
          no: i + 1, name: v.driver_name, company: company(v), id: v.driver_id_number, address: v.driver_address, remark: v.plate_no,
        })),
        11,
      );
      // trang CCCD: một tiêu đề cho từng người, chừa chỗ dán ảnh
      xml = repeat(xml, "w:p", "c", crane.map((v) => ({ title: `${v.driver_name} (${v.plate_no})` })));
      return fillText(xml, {
        v_requester: g.visitor_requester_name,
        v_position: g.visitor_requester_position,
        v_company: g.visitor_requester_company,
        v_phone: g.visitor_requester_phone,
        v_purpose: g.visit_purpose,
        time: g.bring_in_time,
        gate: g.gate,
        from: dmy(g.bring_in_from),
        to: dmy(g.bring_in_to),
      });
    });

  return renderDocx(GATE_DOCS[key].file, (xml) =>
    repeatBody(
      xml,
      "i",
      crane.map((v, i) => ({
        no: inductionNo(g, i, crane.length),
        name: v.driver_name,
        address: v.driver_address,
        contractor: g.visitor_requester_company || "BDCC",
        phone: v.driver_phone,
        company: company(v),
        date: dmy(g.bring_in_from),
      })),
    ),
  );
}
