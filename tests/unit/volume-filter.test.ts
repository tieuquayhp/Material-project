import { describe, expect, it } from "vitest";
import { parseVolumeFilter, volumeQuery } from "@/lib/volume";

const A = "11111111-1111-1111-1111-111111111111";
const B = "22222222-2222-2222-2222-222222222222";

describe("bộ lọc khối lượng nhiều NCC", () => {
  it("đọc nhiều ncc lặp lại, bỏ giá trị sai và trùng", () => {
    expect(parseVolumeFilter({ ncc: [A, B, A, "x"] }).ncc).toEqual([A, B]);
  });
  it("một ncc hoặc không có", () => {
    expect(parseVolumeFilter({ ncc: A }).ncc).toEqual([A]);
    expect(parseVolumeFilter({}).ncc).toEqual([]);
  });
  it("tạo lại query giữ đủ các ncc", () => {
    const qs = volumeQuery(parseVolumeFilter({ ncc: [A, B], q: "thép" }));
    const u = new URLSearchParams(qs);
    expect(u.getAll("ncc")).toEqual([A, B]);
    expect(u.get("q")).toBe("thép");
    expect(volumeQuery(parseVolumeFilter({}))).toBe("");
  });
});
