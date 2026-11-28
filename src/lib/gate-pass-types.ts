// Kiểu dữ liệu dùng chung giữa form (client) và trang (server) của Giấy vào cổng.
export type GatePassStatus = "draft" | "submitted" | "approved" | "rejected" | "cancelled";

export interface GateItem {
  key: string;
  name: string;
  registerNo: string;
  itemType: string;
  unit: string;
  qty: string;
  /** công ty nhận hàng của dòng này và xe chở, dùng để ghép ghi chú "Cấp BĐVĐ xe …" */
  receiverId: string;
  plateNo: string;
  remark: string;
}
export interface GateVehicle {
  key: string;
  plateNo: string;
  vehicleType: string;
  isCrane: boolean;
  driverName: string;
  driverIdNumber: string;
  driverAddress: string;
  driverPhone: string;
  driverCompany: string;
}
export interface GatePassValues {
  passNo: string;
  ctrCode: string;
  companyId: string;
  supplierId: string;
  requestDate: string;
  contractorName: string;
  packageName: string;
  requesterName: string;
  requesterPosition: string;
  requesterPhone: string;
  transportMeans: string;
  bringInFrom: string;
  bringInTo: string;
  bringInTime: string;
  gate: string;
  visitPurpose: string;
  visitorRequesterName: string;
  visitorRequesterPosition: string;
  visitorRequesterCompany: string;
  visitorRequesterPhone: string;
  note: string;
  items: GateItem[];
  vehicles: GateVehicle[];
}

const k = () => Math.random().toString(36).slice(2);
export const emptyItem = (receiverId = ""): GateItem => ({
  key: k(), name: "", registerNo: "", itemType: "", unit: "", qty: "", receiverId, plateNo: "", remark: "",
});

/** Ghi chú theo mẫu LP1PP: "Cấp BĐVĐ xe 67C-122.98" */
export const itemRemark = (short: string, plate: string) =>
  [short && `Cấp ${short}`, plate && `xe ${plate}`].filter(Boolean).join(" ");
export const emptyVehicle = (): GateVehicle => ({
  key: k(),
  plateNo: "",
  vehicleType: "",
  isCrane: false,
  driverName: "",
  driverIdNumber: "",
  driverAddress: "",
  driverPhone: "",
  driverCompany: "",
});

/** Màu chấm trạng thái: dùng lại bảng màu của phiếu đề nghị */
export const gateStatusDot: Record<GatePassStatus, string> = {
  draft: "draft",
  submitted: "in_review",
  approved: "approved",
  rejected: "returned",
  cancelled: "cancelled",
};

