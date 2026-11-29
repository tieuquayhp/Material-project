import { describe, expect, it } from "vitest";
import { csvRecords, parseCsv } from "@/lib/tracking/csv";

describe("parseCsv", () => {
  it("bỏ BOM và dòng trống cuối file", () => {
    expect(parseCsv("﻿a,b\n1,2\n")).toEqual([["a", "b"], ["1", "2"]]);
  });
  it("ô trong ngoặc kép có dấu phẩy, xuống dòng và \"\"", () => {
    expect(parseCsv('a,b\r\n"x, y","dòng 1\ndòng 2"\r\n"có ""ngoặc""",\r\n')).toEqual([
      ["a", "b"],
      ["x, y", "dòng 1\ndòng 2"],
      ['có "ngoặc"', ""],
    ]);
  });
  it("ô trống ở giữa và cuối", () => {
    expect(parseCsv("a,,c,\n")).toEqual([["a", "", "c", ""]]);
  });
  it("csvRecords theo tiêu đề, cắt khoảng trắng", () => {
    const { header, records } = csvRecords("﻿ So_Dot ,ma_ncc\n 1 ,AnNam\n2");
    expect(header).toEqual(["so_dot", "ma_ncc"]);
    expect(records).toEqual([{ so_dot: "1", ma_ncc: "AnNam" }, { so_dot: "2", ma_ncc: "" }]);
  });
});
