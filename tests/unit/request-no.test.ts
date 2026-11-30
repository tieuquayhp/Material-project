import { describe, expect, it } from "vitest";
import { requestSchema } from "@/lib/domain/request-schema";

const base = {
  formType: "other",
  companyId: "6f1c2a3e-4b5d-4e6f-8a9b-0c1d2e3f4a5b",
  requestDate: "2026-11-30",
  requesterName: "A",
  lines: [{ name: "x", unit: "cái", qtyRequested: 1 }],
};
const parse = (requestNo?: string) => requestSchema.safeParse({ ...base, requestNo });

describe("số phiếu nhập tay", () => {
  it("nhận số, số + chữ, bỏ trống", () => {
    for (const n of ["12", "12A", " 7b ", "", undefined]) expect(parse(n).success, String(n)).toBe(true);
    expect(parse(" 7b ").data?.requestNo).toBe("7b");
    expect(parse(undefined).data?.requestNo).toBe("");
  });
  it("từ chối chữ trước số, ký tự lạ, quá dài", () => {
    for (const n of ["A12", "12/TV", "1 2", "12ABCD", "-3"]) expect(parse(n).success, n).toBe(false);
  });
});
