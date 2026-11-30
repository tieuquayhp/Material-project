import { z } from "zod";

export const COMPANIES = ["TV", "VD", "MT", "BDH"] as const;
export type CompanyCode = (typeof COMPANIES)[number];

/** Cột của từng loại file tracking (khai báo một chỗ) */
export const COLUMNS = {
  bao_no: {
    required: ["so_dot", "ma_ncc", "ten_vat_tu"],
    all: [
      "so_dot",
      "ma_ncc",
      "ten_ncc",
      "ten_vat_tu",
      "ngay_lap_ho_so",
      "khoiluong_ky_nay",
      "khoiluong_luy_ke",
      "gia_tri_ky_nay",
      "gia_tri_luy_ke",
    ],
  },
  lan_cap: {
    required: ["ma_ncc", "thau_phu", "lan_cap_hang_luy_ke"],
    all: [
      "ma_ncc",
      "ten_ncc",
      "thau_phu",
      "so_dot",
      "so_lan_cap_trong_dot",
      "lan_cap_hang_luy_ke",
      "so_pdn",
      "ngay_pdn",
      "ghi_chu",
    ],
  },
} as const;

const isoDate = z.string().regex(/^\d{4}-\d{2}-\d{2}$/).nullable();
const company = z.enum(COMPANIES);

export const debitLineSchema = z.object({
  company,
  round: z.number().int(),
  maNcc: z.string().min(1),
  tenNcc: z.string(),
  itemName: z.string().min(1),
  occurrence: z.number().int().min(1),
  docDate: isoDate,
  qtyPeriod: z.number(),
  qtyCum: z.number(),
  amountPeriod: z.number(),
  amountCum: z.number(),
  sourceRow: z.number().int(),
});

export const supplyEventSchema = z.object({
  company,
  maNcc: z.string().min(1),
  tenNcc: z.string(),
  seqCum: z.number().int(),
  round: z.number().int().nullable(),
  seqInRound: z.number().int().nullable(),
  requestNo: z.string(),
  requestDate: isoDate,
  note: z.string(),
  sourceRow: z.number().int(),
});

export const nccInfoSchema = z.object({
  maNcc: z.string().min(1),
  file: z.string(),
  fullName: z.string().nullable(),
  address: z.string().nullable(),
  taxCode: z.string().nullable(),
  representative: z.string().nullable(),
  contractNo: z.string().nullable(),
  contractSignedDate: isoDate,
  note: z.string().nullable(),
});

export const catalogSchema = z.object({
  maNcc: z.string().min(1),
  file: z.string(),
  standardName: z.string().min(1),
  unit: z.string(),
  aliases: z.array(z.string()),
});

export const warningSchema = z.object({
  file: z.string(),
  row: z.number().int().optional(),
  code: z.string(),
  message: z.string(),
});

export const trackingPayloadSchema = z.object({
  fileName: z.string(),
  storagePath: z.string().nullable(),
  versions: z.record(z.string(), z.string()),
  debitLines: z.array(debitLineSchema),
  supplyEvents: z.array(supplyEventSchema),
  nccInfo: z.array(nccInfoSchema),
  catalog: z.array(catalogSchema),
  warnings: z.array(warningSchema),
});

export type TrackingPayload = z.infer<typeof trackingPayloadSchema>;
export type DebitLine = z.infer<typeof debitLineSchema>;
export type SupplyEvent = z.infer<typeof supplyEventSchema>;
export type TrackingWarning = z.infer<typeof warningSchema>;

export type Counts = { new: number; changed: number; unchanged: number; removed: number };

export type TrackingPreview = {
  importId: number;
  versions: Record<string, string>;
  debitLines: Counts;
  supplyEvents: Counts;
  unmatchedSuppliers: { maNcc: string; tenNcc: string; suggestion: { id: string; name: string } | null }[];
  unmatchedMaterials: {
    maNcc: string;
    itemName: string;
    count: number;
    suggestion: { id: string; name: string } | null;
  }[];
  nccInfo: {
    maNcc: string;
    supplierId: string | null;
    fillFields: string[];
    values: Partial<Record<"address" | "tax_code" | "contact_name" | "contract_no" | "contract_signed_date" | "full_name", string | null>>;
    /** gợi ý tạo hợp đồng nguyên tắc từ ncc_info (null khi chưa ghép NCC hoặc file không có số hợp đồng) */
    createContract: { contractNo: string; signedDate: string | null; exists: boolean } | null;
    note: string | null;
  }[];
  alerts: {
    kind: "over_contract" | "outside_contract";
    company: string;
    maNcc: string;
    itemName: string;
    qtyCum: number;
    qtyContract: number | null;
  }[];
  warnings: TrackingWarning[];
  blockingErrors: { code: string; message: string }[];
};

/** Lỗi khi đọc file (dừng toàn bộ) */
export class TrackingFileError extends Error {
  constructor(
    public code: "TRACKING_NO_FILES" | "TRACKING_BAD_COLUMNS",
    public detail: string,
  ) {
    super(`${code}: ${detail}`);
  }
}
