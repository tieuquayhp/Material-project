import { describe, expect, it } from "vitest";
import { shiftFormulaRows, shiftRange, translateFormula } from "@/lib/excel/ooxml/refs";

describe("dịch tham chiếu", () => {
  it("sao chép công thức giữ phần tuyệt đối", () => {
    expect(translateFormula("+ROUND(H22*$E22*$D22,0)", 3, 0)).toBe("+ROUND(H25*$E25*$D25,0)");
    expect(translateFormula("+F21+H21", 0, 1)).toBe("+G21+I21");
    expect(translateFormula("$A$1+B2", 5, 5)).toBe("$A$1+G7");
  });
  it("không đụng chuỗi và tên hàm", () => {
    expect(translateFormula('TEXT(DAY(AA3),"00")&"A1"', 1, 0)).toBe('TEXT(DAY(AA4),"00")&"A1"');
    expect(translateFormula("LOG10(A1)", 1, 0)).toBe("LOG10(A2)");
  });
  it("chèn dòng dịch cả tham chiếu tuyệt đối", () => {
    expect(shiftFormulaRows("SUM(D20:D30)+$D$31", 30, 2)).toBe("SUM(D20:D32)+$D$33");
    expect(shiftFormulaRows("A10", 30, 2)).toBe("A10");
  });
  it("vùng bao qua điểm chèn được kéo dài", () => {
    expect(shiftRange("C20:C30", 30, 4)).toBe("C20:C34");
    expect(shiftRange("A32:S32", 30, 4)).toBe("A36:S36");
    expect(shiftRange("$A$1:$S$48", 30, 4)).toBe("$A$1:$S$52");
    expect(shiftRange("$17:$19", 30, 4)).toBe("$17:$19");
  });
});
