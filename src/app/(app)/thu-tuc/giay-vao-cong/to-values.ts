import type { GatePassDetail } from "@/lib/gate-pass-data";
import { emptyItem, emptyVehicle, type GatePassValues } from "@/lib/gate-pass-types";

const addDays = (iso: string, n: number) => new Date(Date.parse(iso) + n * 864e5).toISOString().slice(0, 10);

/** Đổi giấy đã lưu thành giá trị form. copy = lập giấy mới từ giấy cũ (bỏ số, dời ngày về hôm nay) */
export function toValues(g: GatePassDetail, opts: { copy?: boolean; today?: string } = {}): GatePassValues {
  const span = Math.round((Date.parse(g.bring_in_to) - Date.parse(g.bring_in_from)) / 864e5);
  const from = opts.copy && opts.today ? opts.today : g.bring_in_from;
  return {
    passNo: opts.copy ? "" : g.pass_no,
    ctrCode: g.ctr_code,
    companyId: g.company_id,
    supplierId: g.supplier_id ?? "",
    requestDate: opts.copy && opts.today ? opts.today : g.request_date,
    contractorName: g.contractor_name,
    packageName: g.package_name,
    requesterName: g.requester_name,
    requesterPosition: g.requester_position,
    requesterPhone: g.requester_phone,
    transportMeans: g.transport_means,
    bringInFrom: from,
    bringInTo: opts.copy ? addDays(from, span) : g.bring_in_to,
    bringInTime: g.bring_in_time,
    gate: g.gate,
    visitPurpose: g.visit_purpose,
    visitorRequesterName: g.visitor_requester_name,
    visitorRequesterPosition: g.visitor_requester_position,
    visitorRequesterCompany: g.visitor_requester_company,
    visitorRequesterPhone: g.visitor_requester_phone,
    note: opts.copy ? "" : g.note,
    items: g.gate_pass_items.map((x) => ({
      ...emptyItem(),
      name: x.name,
      registerNo: x.register_no,
      itemType: x.item_type,
      unit: x.unit,
      qty: x.qty == null ? "" : String(x.qty),
      receiverId: x.receiver_company_id ?? g.company_id,
      plateNo: x.plate_no,
      remark: x.remark,
    })),
    vehicles: g.gate_pass_vehicles.map((x) => ({
      ...emptyVehicle(),
      plateNo: x.plate_no,
      vehicleType: x.vehicle_type,
      isCrane: x.is_crane,
      driverName: x.driver_name,
      driverIdNumber: x.driver_id_number,
      driverAddress: x.driver_address,
      driverPhone: x.driver_phone,
      driverCompany: x.driver_company,
    })),
  };
}

/** Giấy mới: điền sẵn người yêu cầu, gói thầu, người HSE… theo giấy gần nhất (nếu có) */
export function newValues(
  me: { fullName: string; position: string; companyId: string | null },
  last: GatePassDetail | null,
  today: string,
): GatePassValues {
  return {
    passNo: "",
    ctrCode: last?.ctr_code ?? "BDCC",
    companyId: me.companyId ?? "",
    supplierId: "",
    requestDate: today,
    contractorName: last?.contractor_name ?? "PTSC/BDCC",
    packageName: last?.package_name ?? "Gói thầu T08",
    requesterName: last?.requester_name || me.fullName,
    requesterPosition: last?.requester_position || me.position,
    requesterPhone: last?.requester_phone ?? "",
    transportMeans: "",
    bringInFrom: addDays(today, 1),
    bringInTo: addDays(today, 1),
    bringInTime: last?.bring_in_time ?? "07h30",
    gate: last?.gate ?? "A2",
    visitPurpose: last?.visit_purpose ?? "Vận hành cẩu tự hành giao hàng",
    visitorRequesterName: last?.visitor_requester_name ?? "",
    visitorRequesterPosition: last?.visitor_requester_position ?? "HSE",
    visitorRequesterCompany: last?.visitor_requester_company ?? "BDCC",
    visitorRequesterPhone: last?.visitor_requester_phone ?? "",
    note: "",
    items: [emptyItem(me.companyId ?? "")],
    vehicles: [emptyVehicle()],
  };
}
