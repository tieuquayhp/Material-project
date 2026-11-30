import { readFileSync, readdirSync } from "node:fs";
import path from "node:path";
import { describe, expect, it } from "vitest";
import { buildPayload, entriesFromZip, parseDate, type SourceEntry } from "@/lib/tracking/build-payload";
import { TrackingFileError } from "@/lib/tracking/types";

const dir = path.join(__dirname, "fixtures");
const fromDisk = (names?: string[]): SourceEntry[] =>
  (names ?? readdirSync(dir).filter((f) => !f.endsWith(".zip"))).map((n) => ({
    path: n,
    text: async () => readFileSync(path.join(dir, n), "utf8"),
  }));
const mem = (files: Record<string, string>): SourceEntry[] =>
  Object.entries(files).map(([p, t]) => ({ path: p, text: async () => t }));

describe("parseDate", () => {
  it("dd/mm/yyyy, ISO, trống, nhiều ngày, ngày sai", () => {
    expect(parseDate("28/08/2026")).toBe("2026-08-28");
    expect(parseDate("2026-07-07")).toBe("2026-07-07");
    expect(parseDate("")).toBeNull();
    expect(parseDate("17/09/2026; 24/09/2026")).toBe("2026-09-17");
    expect(parseDate("31/02/2026")).toBeNull();
  });
});

describe("buildPayload", () => {
  it("đọc fixture thật: phiên bản, dòng báo nợ, lần cấp, ncc_info, danh mục", async () => {
    const p = await buildPayload(fromDisk(), "5 file");
    expect(p.versions.bao_no_TV).toBe("tracking_bao_no_TV_v72.csv");
    expect(p.versions.lan_cap).toBe("tracking_lan_cap_hang_thau_phu_v26.csv");
    expect(p.debitLines.filter((d) => d.company === "TV")).toHaveLength(16);
    expect(p.debitLines.filter((d) => d.company === "VD")).toHaveLength(13);
    expect(p.supplyEvents).toHaveLength(25);
    const an = p.nccInfo.find((n) => n.maNcc === "AnNam")!;
    expect(an).toMatchObject({ contractNo: "01.2026/HĐNT/THU-AN", contractSignedDate: "2026-07-07", taxCode: null });
    expect(an.note).toContain("CẦN người dùng xác nhận");
    expect(p.nccInfo.find((n) => n.maNcc === "VinaSteel")?.representative).toBe("Bà Nguyễn Thị B – Giám đốc");
    expect(p.catalog.some((c) => c.maNcc === "AnNam" && c.unit === "Đôi")).toBe(true);
  });

  it("occurrence 1, 2 cho dòng trùng khoá ở VĐ và cảnh báo ngày trống", async () => {
    const p = await buildPayload(fromDisk(), "x");
    const mai = p.debitLines.filter((d) => d.company === "VD" && d.itemName === "Máy mài cầm tay 1002A");
    expect(mai.map((d) => [d.occurrence, d.qtyPeriod])).toEqual([[1, 1], [2, 15]]);
    const day = p.debitLines.find((d) => d.itemName.startsWith("Dây bơm bùn") && d.occurrence === 1)!;
    expect(day.itemName).toBe("Dây bơm bùn 6m, phụ kiện của máy bơm bùn, hiệu: Fuki, mới 100%");
    const gach = p.debitLines.find((d) => d.maNcc === "DangLe")!;
    expect(gach.docDate).toBeNull();
    expect(gach.qtyCum).toBe(3465);
    expect(p.warnings.some((w) => w.code === "empty_date" && w.file === "tracking_bao_no_VD_v74.csv")).toBe(true);
  });

  it("lần cấp: ngày đầu khi có nhiều PĐN, cảnh báo N nhảy số", async () => {
    const p = await buildPayload(
      mem({
        "tracking_bao_no_TV.csv": "so_dot,ma_ncc,ten_vat_tu\n1,A,X\n",
        "tracking_lan_cap_hang_thau_phu.csv":
          "ma_ncc,ten_ncc,thau_phu,so_dot,so_lan_cap_trong_dot,lan_cap_hang_luy_ke,so_pdn,ngay_pdn,ghi_chu\n" +
          "A,a,TV,1,1,1,1/TV; 2/TV,17/09/2026; 24/09/2026,\nA,a,VĐ,2,1,1,,,\nA,a,TV,3,1,3,,,\n",
      }),
      "x",
    );
    expect(p.supplyEvents[0].requestDate).toBe("2026-09-17");
    expect(p.supplyEvents[1].company).toBe("VD");
    expect(p.warnings.filter((w) => w.code === "seq_gap")).toHaveLength(1);
  });

  it("file Ban điều hành (BDH) được đọc như một công ty; lần cấp 'Ban điều hành' cũng nhận ra", async () => {
    const hdr = "so_dot,ma_ncc,ten_ncc,ten_vat_tu,ngay_lap_ho_so,khoiluong_ky_nay,khoiluong_luy_ke,gia_tri_ky_nay,gia_tri_luy_ke\n";
    const p = await buildPayload(
      mem({ "tracking_bao_no_BDH_v2.csv": hdr + "2,AnThinh,An Thinh,Đá mi,07/09/2026,5,5,3909090,3909090\n" }),
      "x",
    );
    expect(p.debitLines).toHaveLength(1);
    expect(p.debitLines[0]).toMatchObject({ company: "BDH", maNcc: "AnThinh", amountPeriod: 3909090 });
  });

  it("thiếu cột bắt buộc → TRACKING_BAD_COLUMNS nêu file và cột", async () => {
    const run = buildPayload(mem({ "tracking_bao_no_MT_v3.csv": "so_dot,ma_ncc\n1,A\n" }), "x");
    await expect(run).rejects.toBeInstanceOf(TrackingFileError);
    await expect(run).rejects.toThrow(/tracking_bao_no_MT_v3\.csv: thiếu cột ten_vat_tu/);
  });

  it("không có file báo nợ → TRACKING_NO_FILES", async () => {
    await expect(buildPayload(mem({ "ncc_info_A.json": "{}" }), "x")).rejects.toThrow(/TRACKING_NO_FILES/);
  });

  it("file nén: chỉ lấy thư mục Du lieu luy ke, bỏ _luu_tru và .bak", async () => {
    const entries = await entriesFromZip(readFileSync(path.join(dir, "Du lieu luy ke.zip")));
    const p = await buildPayload(entries, "Du lieu luy ke.zip");
    expect(p.versions.bao_no_TV).toBe("tracking_bao_no_TV_v72.csv");
    expect(Object.keys(p.versions).sort()).toEqual([
      "bao_no_MT", "bao_no_TV", "bao_no_VD", "danh_muc:AnNam", "lan_cap", "ncc_info:AnNam", "ncc_info:VinaSteel",
    ]);
  });
});
