import { describe, expect, it } from "vitest";
import { docDate, docUnits, fold, nextDocNo, type DocRow } from "@/lib/docs";

const den: DocRow = { id: "1", no: 5, code: "", content: "x", received_date: "2026-12-01", issuer: "Sở A", issued_date: "2026-11-28" };
const di: DocRow = { id: "2", no: 2, code: "", content: "y", issued_date: "2026-12-02", recipients: ["A", "B"] };

describe("sổ văn bản", () => {
  it("số gợi ý = số lớn nhất + 1, bắt đầu từ 1", () => {
    expect(nextDocNo([])).toBe(1);
    expect(nextDocNo([{ no: 3 }, { no: 9 }, { no: 4 }])).toBe(10);
  });
  it("ngày và đơn vị theo loại", () => {
    expect(docDate(den, "den")).toBe("2026-12-01");
    expect(docDate(di, "di")).toBe("2026-12-02");
    expect(docUnits(den, "den")).toEqual(["Sở A"]);
    expect(docUnits(di, "di")).toEqual(["A", "B"]);
  });
  it("tìm không dấu", () => {
    expect(fold("Thông báo ĐẤT")).toBe("thong bao dat");
  });
});
