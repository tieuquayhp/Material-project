import { describe, expect, it } from "vitest";
import JSZip from "jszip";
import { fillText, repeat, repeatBody } from "@/lib/word/fill-docx";
import { buildGateDoc } from "@/lib/word/gate-pass-docs";
import type { GatePassDetail } from "@/lib/gate-pass-data";

const docXml = async (buf: Buffer) => (await JSZip.loadAsync(buf)).file("word/document.xml")!.async("string");
const veh = (plate: string, crane: boolean, name = "", id = "") => ({
  line_no: 1, plate_no: plate, vehicle_type: "", is_crane: crane, driver_name: name, driver_id_number: id,
  driver_address: "Long Xuyên, An Giang", driver_phone: "", driver_company: "",
});
const g = {
  pass_no: "0001.MAT.BDCC.LP1PP.20261024", pass_seq: 1, ctr_code: "BDCC", request_date: "2026-10-23",
  contractor_name: "PTSC/BDCC", package_name: "Gói thầu T08", requester_name: "Trương Minh Thưởng", requester_position: "", requester_phone: "",
  transport_means: "", bring_in_from: "2026-10-24", bring_in_to: "2026-10-25", bring_in_time: "07h30", gate: "A2",
  visit_purpose: "Vận hành cẩu tự hành giao hàng", visitor_requester_name: "PHAN MINH TÂM", visitor_requester_position: "HSE",
  visitor_requester_company: "BDCC", visitor_requester_phone: "", suppliers: { name: "An Nam" },
  gate_pass_items: [
    { line_no: 1, name: "Gạch <Block>", register_no: "", item_type: "", unit: "Viên", qty: 525, remark: "Cấp BĐVĐ xe 67C-122.98" },
    { line_no: 2, name: "Gạch Block", register_no: "", item_type: "", unit: "Viên", qty: 825, remark: "" },
  ],
  gate_pass_vehicles: [veh("67C-122.98", true, "Trương Ngọc Hoà", "092078005756"), veh("67C-111.40", false), veh("67C-034.97", true, "Nguyễn Văn B", "0010")],
} as unknown as GatePassDetail;

describe("fill-docx", () => {
  it("thay placeholder và escape XML", () => {
    expect(fillText("<w:t>{{a}}-{{b}}</w:t>", { a: "x&y" })).toBe("<w:t>x&amp;y-</w:t>");
  });
  it("nhân dòng mẫu và thêm dòng trống cho đủ", () => {
    const xml = '<w:tbl><w:tr><w:trPr/><w:t>{{m.no}} {{m.name}}</w:t></w:tr></w:tbl>';
    const out = repeat(xml, "w:tr", "m", [{ no: 1, name: "A" }], 3);
    expect(out.match(/<w:tr>/g)).toHaveLength(3);
    expect(out).toContain("1 A");
    expect(out).toContain("<w:t>3 </w:t>");
  });
  it("lặp cả trang, bản sau ngắt trang", () => {
    const xml = "<w:document><w:body><w:p><w:t>{{i.name}}</w:t></w:p><w:sectPr/></w:body></w:document>";
    const out = repeatBody(xml, "i", [{ name: "A" }, { name: "B" }]);
    expect(out).toContain("<w:t>A</w:t></w:p><w:p><w:pPr><w:pageBreakBefore/></w:pPr><w:t>B</w:t>");
  });
});

describe("3 mẫu LP1PP", () => {
  it("giấy phép VTTB: đủ vật tư, không sót placeholder", async () => {
    const xml = await docXml(await buildGateDoc("giay-phep", g));
    expect(xml).not.toMatch(/\{\{/);
    expect(xml).toContain("0001.MAT.BDCC.LP1PP.20261024");
    expect(xml).toContain("Gạch &lt;Block&gt;");
    expect(xml).toContain("07h30, 24/10/2026");
  });
  it("visitor request chỉ có lái xe của xe cẩu", async () => {
    const xml = await docXml(await buildGateDoc("visitor-request", g));
    expect(xml).not.toMatch(/\{\{/);
    expect(xml).toContain("092078005756");
    expect(xml).toContain("Nguyễn Văn B");
    expect(xml).not.toContain("67C-111.40");
  });
  it("safety induction: mỗi lái xe cẩu một trang, số huấn luyện theo mẫu", async () => {
    const xml = await docXml(await buildGateDoc("safety-induction", g));
    expect(xml).not.toMatch(/\{\{/);
    expect(xml).toContain("20261024.PTSC.BDCC.0001-1");
    expect(xml).toContain("20261024.PTSC.BDCC.0001-2");
    expect(xml.match(/pageBreakBefore/g)).toHaveLength(1);
  });
});
