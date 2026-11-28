import { describe, expect, it } from "vitest";
import { cumulativeRatio, kgFromBars } from "@/lib/domain/steel";
import { requestSchema, requestWarnings } from "@/lib/domain/request-schema";

describe("quy đổi thép", () => {
  it("180 cây D16 × 11,7 m × 1,58 kg/m = 3.327 kg", () => {
    expect(kgFromBars(180, 11.7, 1.58)).toBe(3327);
  });
  it("thiếu dữ liệu → null", () => {
    expect(kgFromBars(null, 11.7, 1.58)).toBeNull();
  });
  it("tỉ lệ luỹ kế", () => {
    expect(cumulativeRatio(5000, 10)).toBe(0.5);
    expect(cumulativeRatio(5000, null)).toBeNull();
  });
});

describe("kiểm tra phiếu", () => {
  const base = {
    formType: "other" as const,
    companyId: "00000000-0000-4000-8000-000000000001",
    requestDate: "2026-10-07",
    requesterName: "Nguyễn Văn A",
    lines: [{ name: "Dây điện", unit: "Mét", qtyRequested: 300 }],
  };
  it("hợp lệ", () => expect(requestSchema.safeParse(base).success).toBe(true));
  it("duyệt vượt yêu cầu bị chặn", () => {
    const r = requestSchema.safeParse({ ...base, lines: [{ ...base.lines[0], qtyApproved: 301 }] });
    expect(r.success).toBe(false);
  });
  it("phiếu Thép cần đơn trọng", () => {
    expect(requestSchema.safeParse({ ...base, formType: "steel" }).success).toBe(false);
  });
  it("cảnh báo ngày dự kiến sớm hơn", () => {
    expect(requestWarnings({ requestDate: "2026-10-07", expectedDate: "2026-10-01" })).toHaveLength(1);
  });
});
