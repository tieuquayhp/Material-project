import type { GatePassDetail } from "@/lib/gate-pass-data";
import { emptyPerson, emptyVehicle, type GatePassValues } from "@/lib/gate-pass-types";

/** Đổi giấy đã lưu thành giá trị form; copy = lập giấy mới từ giấy cũ (bỏ số, đổi ngày về hôm nay) */
export function toValues(g: GatePassDetail, opts: { copy?: boolean; today?: string } = {}): GatePassValues {
  const span = Math.round((Date.parse(g.valid_to) - Date.parse(g.valid_from)) / 864e5);
  const from = opts.copy && opts.today ? opts.today : g.valid_from;
  const to = opts.copy && opts.today ? new Date(Date.parse(from) + span * 864e5).toISOString().slice(0, 10) : g.valid_to;
  return {
    passNo: opts.copy ? "" : g.pass_no,
    companyId: g.company_id,
    purpose: g.purpose,
    supplierId: g.supplier_id ?? "",
    content: g.content,
    workArea: g.work_area,
    gate: g.gate,
    validFrom: from,
    validTo: to,
    contactName: g.contact_name,
    contactPhone: g.contact_phone,
    note: g.note,
    people: g.gate_pass_people.map((x) => ({
      ...emptyPerson(),
      fullName: x.full_name,
      idNumber: x.id_number,
      birthYear: x.birth_year ? String(x.birth_year) : "",
      phone: x.phone,
      job: x.job,
      note: x.note,
    })),
    vehicles: g.gate_pass_vehicles.map((x) => ({
      ...emptyVehicle(),
      plateNo: x.plate_no,
      vehicleType: x.vehicle_type,
      driverName: x.driver_name,
      cargo: x.cargo,
      note: x.note,
    })),
  };
}
