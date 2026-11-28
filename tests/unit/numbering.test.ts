import { describe, expect, it } from "vitest";
import { formatRequestNo, normalizeRequestNo, parseRequestNo, type CompanyNumbering } from "@/lib/domain/numbering";

const companies: CompanyNumbering[] = [
  { code: "TV", numberSuffix: "TV", numberAliases: ["BĐTV"] },
  { code: "VD", numberSuffix: "BĐVĐ", numberAliases: ["VD", "BĐVD"] },
  { code: "MT", numberSuffix: "BĐMT", numberAliases: ["MT"] },
];

describe("số phiếu", () => {
  it("định dạng theo công ty", () => {
    expect(formatRequestNo(128, companies[0])).toBe("128/TV");
    expect(formatRequestNo(112, companies[1])).toBe("112/BĐVĐ");
  });
  it("từ chối số không hợp lệ", () => {
    expect(() => formatRequestNo(0, companies[0])).toThrow();
  });
  it("đọc số gõ tay", () => {
    expect(parseRequestNo("127/ TV")).toEqual({ seq: 127, variant: "", suffix: "TV" });
    expect(parseRequestNo("04A/TV")).toEqual({ seq: 4, variant: "A", suffix: "TV" });
    expect(parseRequestNo("PĐN 76- BĐTV")).toEqual({ seq: 76, variant: "", suffix: "BĐTV" });
    expect(parseRequestNo("abc")).toBeNull();
  });
  it("chuẩn hoá dữ liệu cũ", () => {
    expect(normalizeRequestNo("127/ TV", companies)).toBe("127/TV");
    expect(normalizeRequestNo("76/BĐTV", companies)).toBe("76/TV");
    expect(normalizeRequestNo("111/ BĐVĐ", companies)).toBe("111/BĐVĐ");
    expect(normalizeRequestNo("04B/TV", companies)).toBe("4B/TV");
    expect(normalizeRequestNo("5/XYZ", companies)).toBeNull();
  });
});
