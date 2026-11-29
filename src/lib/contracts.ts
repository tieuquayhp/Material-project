/** Hợp đồng NCC (spec 002 / US2): kiểu dữ liệu và nhãn dùng chung cho trang và form */
export type ContractKind = "framework" | "sale" | "appendix";
export type ContractStatus = "active" | "expiring" | "expired" | "not_started" | "cancelled";

export const KIND_LABEL: Record<ContractKind, string> = {
  framework: "Hợp đồng nguyên tắc",
  sale: "Hợp đồng mua bán",
  appendix: "Phụ lục",
};
export const STATUS_LABEL: Record<ContractStatus, string> = {
  active: "Còn hiệu lực",
  expiring: "Sắp hết hạn",
  expired: "Hết hiệu lực",
  not_started: "Chưa hiệu lực",
  cancelled: "Đã huỷ",
};

export const CONTRACT_SELECT =
  "id, contract_no, kind, parent_id, parent_no, supplier_id, supplier_name, signed_date, valid_from, valid_to, note, source, source_ref, status, cancelled_at, cancel_reason, created_at";

export interface ContractRow {
  id: string;
  contract_no: string;
  kind: ContractKind;
  parent_id: string | null;
  parent_no: string | null;
  supplier_id: string;
  supplier_name: string | null;
  signed_date: string | null;
  valid_from: string | null;
  valid_to: string | null;
  note: string;
  source: "manual" | "ncc_info";
  source_ref: string | null;
  status: ContractStatus;
  cancelled_at: string | null;
  cancel_reason: string | null;
  created_at: string;
}

export interface ContractFormLine {
  key: string;
  materialId: string;
  unit: string;
  qty: string;
  note: string;
}
export interface ContractFormValues {
  contractNo: string;
  kind: ContractKind;
  parentId: string;
  supplierId: string;
  signedDate: string;
  validFrom: string;
  validTo: string;
  note: string;
  companyIds: string[];
  lines: ContractFormLine[];
}

export const emptyContractLine = (): ContractFormLine => ({
  key: Math.random().toString(36).slice(2),
  materialId: "",
  unit: "",
  qty: "",
  note: "",
});
