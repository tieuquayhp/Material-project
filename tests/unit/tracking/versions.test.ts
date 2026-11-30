import { describe, expect, it } from "vitest";
import { classify, pickLatest } from "@/lib/tracking/versions";

describe("classify", () => {
  it("nhận diện 5 loại", () => {
    expect(classify("tracking_bao_no_TV_v72.csv")).toMatchObject({ kind: "bao_no_TV", version: 72 });
    expect(classify("TRACKING_BAO_NO_vd.csv")).toMatchObject({ kind: "bao_no_VD", version: 1 });
    expect(classify("tracking_bao_no_BDH_v2.csv")).toMatchObject({ kind: "bao_no_BDH", version: 2 });
    expect(classify("tracking_lan_cap_hang_thau_phu_v26.csv")).toMatchObject({ kind: "lan_cap", version: 26 });
    expect(classify("ncc_info_AnNam.json")).toMatchObject({ kind: "ncc_info", ncc: "AnNam", key: "ncc_info:AnNam" });
    expect(classify("danh_muc_vat_tu_Ha_Thanh_v3.json")).toMatchObject({ kind: "danh_muc", ncc: "Ha_Thanh", version: 3 });
    expect(classify("NCC_INDEX.json")).toMatchObject({ kind: "ncc_index" });
  });
  it("bỏ file sao lưu, thư mục lưu trữ và file không liên quan", () => {
    expect(classify("tracking_bao_no_TV_v72.csv.bak_20261128")).toBeNull();
    expect(classify("x/_luu_tru/tracking_bao_no_TV_v99.csv")).toBeNull();
    expect(classify("x/_to_delete/tracking_bao_no_TV_v99.csv")).toBeNull();
    expect(classify("x/rebuild_2026/tracking_bao_no_TV_v99.csv")).toBeNull();
    expect(classify("tracking_luy_ke_TV.csv")).toBeNull();
    expect(classify("tracking_bao_no_theo_vat_tu_DangLe_v3.csv")).toBeNull();
    expect(classify("README_AnNam.md")).toBeNull();
  });
});

describe("pickLatest", () => {
  it("chọn phiên bản lớn nhất, không hậu tố = v1", () => {
    const m = pickLatest(["tracking_bao_no_TV_v70.csv", "tracking_bao_no_TV_v72.csv", "tracking_bao_no_TV.csv", "ncc_info_AnNam.json", "ncc_info_AnNam_v2.json"]);
    expect(m.get("bao_no_TV")?.path).toBe("tracking_bao_no_TV_v72.csv");
    expect(m.get("ncc_info:AnNam")?.path).toBe("ncc_info_AnNam_v2.json");
  });
  it("chỉ xét thư mục Du lieu luy ke nếu có", () => {
    const m = pickLatest([
      "Long Phu/tracking_bao_no_TV_v98.csv",
      "Long Phu/Du lieu luy ke/tracking_bao_no_TV_v72.csv",
      "Long Phu/Du lieu luy ke/_luu_tru/tracking_bao_no_TV_v99.csv",
    ]);
    expect(m.get("bao_no_TV")?.path).toBe("Long Phu/Du lieu luy ke/tracking_bao_no_TV_v72.csv");
  });
  it("không có thư mục Du lieu luy ke: lấy tầng nông nhất", () => {
    const m = pickLatest(["data/tracking_bao_no_MT_v2.csv", "data/sub/tracking_bao_no_MT_v9.csv"]);
    expect(m.get("bao_no_MT")?.path).toBe("data/tracking_bao_no_MT_v2.csv");
  });
});
