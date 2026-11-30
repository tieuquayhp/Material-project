import { z } from "zod";
import { vi } from "@/lib/i18n/vi";

const isoDate = z.string().regex(/^\d{4}-\d{2}-\d{2}$/, "Ngày không hợp lệ");
const optDate = isoDate.nullable().optional();
const nonNeg = z.number().nonnegative("Phải là số không âm");

// data-model.md → request_lines
export const requestLineSchema = z
  .object({
    id: z.string().uuid().optional(),
    materialId: z.string().uuid().nullable().optional(),
    name: z.string().trim().min(1, "Chưa nhập tên vật tư"),
    unit: z.string().trim().min(1, "Chưa nhập đơn vị tính"),
    qtyRequested: z.number().positive("Số lượng yêu cầu phải lớn hơn 0"),
    qtyApproved: nonNeg.nullable().optional(),
    specText: z.string().optional().default(""),
    purpose: z.string().optional().default(""),
    neededDate: optDate,
    // chỉ phiếu Thép
    designQtyT: nonNeg.nullable().optional(),
    barLengthM: z.number().positive().nullable().optional(),
    unitWeight: z.number().positive().nullable().optional(),
    stockPcs: nonNeg.nullable().optional(),
    stockKg: nonNeg.nullable().optional(),
  })
  .refine((l) => l.qtyApproved == null || l.qtyApproved <= l.qtyRequested, {
    message: vi.errors.QTY_EXCEEDS_REQUESTED,
    path: ["qtyApproved"],
  });

// data-model.md → requests
export const requestSchema = z
  .object({
    formType: z.enum(["steel", "other"]),
    companyId: z.string().uuid(),
    /** Số phiếu do người dùng nhập: "12" hoặc "12A" (hậu tố công ty tự thêm). Bỏ trống → hệ thống tự cấp / giữ nguyên */
    requestNo: z
      .string()
      .trim()
      .regex(/^([0-9]{1,6}[A-Za-z]{0,3})?$/, "Số phiếu gồm số và tối đa 3 chữ cái, ví dụ 12 hoặc 12A")
      .optional()
      .default(""),
    requestDate: isoDate,
    roundLabel: z.string().optional().default(""),
    workItemId: z.string().uuid().nullable().optional(),
    requesterName: z.string().trim().min(1, "Chưa nhập người đề nghị"),
    requesterPosition: z.string().optional().default(""),
    addressees: z.array(z.string()).default([]),
    deliveryPlace: z.string().optional().default(""),
    receiverName: z.string().optional().default(""),
    debitCompanyText: z.string().optional().default(""),
    expectedDate: optDate,
    note: z.string().optional().default(""),
    lines: z.array(requestLineSchema).min(1, "Phiếu phải có ít nhất một dòng vật tư"),
  })
  .superRefine((r, ctx) => {
    if (r.formType !== "steel") return;
    r.lines.forEach((l, i) => {
      if (l.barLengthM == null || l.unitWeight == null)
        ctx.addIssue({ code: "custom", path: ["lines", i, "unitWeight"], message: "Phiếu Thép cần chiều dài cây và đơn trọng" });
    });
  });

export type RequestInput = z.infer<typeof requestSchema>;
export type RequestLineInput = z.infer<typeof requestLineSchema>;

/** Cảnh báo không chặn lưu (spec: ngày dự kiến sớm hơn ngày đề nghị). */
export function requestWarnings(r: Pick<RequestInput, "requestDate" | "expectedDate">): string[] {
  const w: string[] = [];
  if (r.expectedDate && r.expectedDate < r.requestDate) w.push(vi.warnings.EXPECTED_BEFORE_REQUEST);
  return w;
}
