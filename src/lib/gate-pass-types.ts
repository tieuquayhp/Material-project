// Kiểu dữ liệu dùng chung giữa form (client) và trang (server) của Giấy vào cổng.
export type GatePassStatus = "draft" | "submitted" | "approved" | "rejected" | "cancelled";
export type GatePassPurpose = "delivery" | "work" | "equipment" | "visit";

export interface GatePerson {
  key: string;
  fullName: string;
  idNumber: string;
  birthYear: string;
  phone: string;
  job: string;
  note: string;
}
export interface GateVehicle {
  key: string;
  plateNo: string;
  vehicleType: string;
  driverName: string;
  cargo: string;
  note: string;
}
export interface GatePassValues {
  passNo: string;
  companyId: string;
  purpose: GatePassPurpose;
  supplierId: string;
  content: string;
  workArea: string;
  gate: string;
  validFrom: string;
  validTo: string;
  contactName: string;
  contactPhone: string;
  note: string;
  people: GatePerson[];
  vehicles: GateVehicle[];
}

const k = () => Math.random().toString(36).slice(2);
export const emptyPerson = (): GatePerson => ({ key: k(), fullName: "", idNumber: "", birthYear: "", phone: "", job: "", note: "" });
export const emptyVehicle = (): GateVehicle => ({ key: k(), plateNo: "", vehicleType: "", driverName: "", cargo: "", note: "" });

/** Màu chấm trạng thái: dùng lại bảng màu của phiếu đề nghị */
export const gateStatusDot: Record<GatePassStatus, string> = {
  draft: "draft",
  submitted: "in_review",
  approved: "approved",
  rejected: "returned",
  cancelled: "cancelled",
};
