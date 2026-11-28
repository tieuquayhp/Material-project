// Dựng file PDF Giấy vào cổng (đăng ký người và phương tiện vào công trường). Bố cục tạm, chờ mẫu chính thức.
import { readFileSync } from "node:fs";
import PdfPrinter from "pdfmake";
import type { Content, TableCell, TDocumentDefinitions } from "pdfmake/interfaces";
import { FONT_FILES, STAMP_FILE, TEXT } from "./layout";

export interface GatePassPdf {
  passNo: string;
  companyName: string;
  projectName: string;
  purpose: string;
  supplierName: string;
  content: string;
  workArea: string;
  gate: string;
  validFrom: string;
  validTo: string;
  contactName: string;
  contactPhone: string;
  note: string;
  createdAt: string;
  creator: { name: string; position: string };
  approved: { name: string; at: string } | null;
  people: { fullName: string; idNumber: string; birthYear: number | null; phone: string; job: string }[];
  vehicles: { plateNo: string; vehicleType: string; driverName: string; cargo: string }[];
}

export const GATE_TEXT = {
  title: "GIẤY ĐỀ NGHỊ CHO NGƯỜI VÀ PHƯƠNG TIỆN VÀO CÔNG TRƯỜNG",
  to: (project: string) => [`- Ban điều hành dự án ${project};`, "- Bộ phận bảo vệ cổng công trường."],
  commit:
    "Chúng tôi cam kết toàn bộ người và phương tiện nêu trên chấp hành đúng nội quy công trường, quy định về an toàn lao động, phòng chống cháy nổ và vệ sinh môi trường; chỉ hoạt động trong khu vực và thời gian được phép.",
  signCreator: "NGƯỜI LẬP",
  signCompany: "ĐƠN VỊ ĐỀ NGHỊ",
  signApprover: "BAN ĐIỀU HÀNH DỰ ÁN",
};

const printer = new PdfPrinter({ Times: FONT_FILES });
let stamp: string | null = null;
const stampData = () => (stamp ??= `data:image/png;base64,${readFileSync(STAMP_FILE).toString("base64")}`);
const dmy = (iso?: string | null) => (iso ? iso.slice(0, 10).split("-").reverse().join("/") : "");
const H = (text: string): TableCell => ({ text, bold: true, alignment: "center", fillColor: "#dbeef4" });
const C = (text: string | number | null | undefined, align: "left" | "center" = "left"): TableCell => ({ text: String(text ?? ""), alignment: align });
const TIGHT = { paddingLeft: () => 3, paddingRight: () => 3, paddingTop: () => 2, paddingBottom: () => 2 };

export function gatePassDefinition(g: GatePassPdf): TDocumentDefinitions {
  const d = g.createdAt.slice(0, 10).split("-");
  const range = g.validFrom === g.validTo ? `ngày ${dmy(g.validFrom)}` : `từ ngày ${dmy(g.validFrom)} đến ngày ${dmy(g.validTo)}`;
  const line = (label: string, value: string): Content => (value ? { text: [{ text: `${label}: `, bold: true }, value], margin: [0, 1, 0, 1] } : "");

  const people: Content = g.people.length
    ? [
        { text: `I. DANH SÁCH NGƯỜI (${g.people.length} người)`, bold: true, margin: [0, 8, 0, 3] },
        {
          table: {
            headerRows: 1,
            widths: [22, "*", 80, 44, 70, 80],
            body: [
              [H("TT"), H("Họ và tên"), H("Số CCCD"), H("Năm sinh"), H("Số điện thoại"), H("Chức danh")],
              ...g.people.map((p, i) => [C(i + 1, "center"), C(p.fullName), C(p.idNumber, "center"), C(p.birthYear, "center"), C(p.phone, "center"), C(p.job)]),
            ],
          },
          layout: TIGHT,
        },
      ]
    : "";
  const vehicles: Content = g.vehicles.length
    ? [
        { text: `${g.people.length ? "II" : "I"}. DANH SÁCH PHƯƠNG TIỆN (${g.vehicles.length} xe)`, bold: true, margin: [0, 8, 0, 3] },
        {
          table: {
            headerRows: 1,
            widths: [22, 80, 100, 100, "*"],
            body: [
              [H("TT"), H("Biển số"), H("Loại xe"), H("Lái xe"), H("Hàng hoá chở theo")],
              ...g.vehicles.map((v, i) => [C(i + 1, "center"), C(v.plateNo, "center"), C(v.vehicleType), C(v.driverName), C(v.cargo)]),
            ],
          },
          layout: TIGHT,
        },
      ]
    : "";

  const sign = (title: string, name: string, extra?: Content) => ({
    width: "*" as const,
    stack: [
      { text: title, bold: true, alignment: "center" },
      { text: "(Ký, ghi rõ họ tên)", italics: true, alignment: "center", fontSize: 9 },
      extra ?? { text: "", margin: [0, 50, 0, 0] },
      { text: name, bold: true, alignment: "center" },
    ] as Content[],
  });

  return {
    pageSize: "A4",
    pageMargins: [36, 30, 36, 30],
    defaultStyle: { font: "Times", fontSize: 11, lineHeight: 1.15 },
    info: { title: `Giấy vào cổng ${g.passNo}` },
    content: [
      {
        columns: [
          {
            width: "40%",
            stack: [
              { text: `CÔNG TY ${g.companyName.toUpperCase()}`, bold: true, alignment: "center" },
              { canvas: [{ type: "line", x1: 60, y1: 2, x2: 160, y2: 2, lineWidth: 0.7 }], alignment: "center", margin: [0, 0, 0, 2] },
              { text: `Số: ${g.passNo}`, alignment: "center" },
            ],
          },
          {
            width: "*",
            stack: [
              { text: TEXT.nation, bold: true, alignment: "center" },
              { text: TEXT.motto, bold: true, alignment: "center", decoration: "underline" },
            ],
          },
        ],
      },
      { text: `Long Phú, ngày ${d[2]} tháng ${d[1]} năm ${d[0]}`, italics: true, alignment: "right", margin: [0, 8, 0, 8] },
      { text: GATE_TEXT.title, bold: true, fontSize: 14, alignment: "center", margin: [0, 0, 0, 6] },
      {
        columns: [
          { width: "22%", text: "" },
          { width: "auto", text: "Kính gửi:", margin: [0, 0, 6, 0] },
          { width: "*", stack: GATE_TEXT.to(g.projectName) },
        ],
        margin: [0, 0, 0, 6],
      },
      {
        text: `Công ty ${g.companyName} đề nghị Ban điều hành dự án cho phép người và phương tiện dưới đây được vào công trường ${range}.`,
        margin: [0, 0, 0, 4],
      },
      line("Mục đích", g.purpose),
      line("Nội dung công việc / hàng hoá", g.content),
      line("Nhà cung cấp / đơn vị đi cùng", g.supplierName),
      line("Khu vực làm việc", g.workArea),
      line("Cổng vào", g.gate),
      line("Người phụ trách liên hệ", [g.contactName, g.contactPhone].filter(Boolean).join(" - ")),
      line("Ghi chú", g.note),
      people,
      vehicles,
      { text: GATE_TEXT.commit, margin: [0, 10, 0, 14], alignment: "justify" },
      {
        unbreakable: true,
        columns: [
          sign(GATE_TEXT.signCreator, g.creator.name),
          sign(GATE_TEXT.signCompany, ""),
          sign(
            GATE_TEXT.signApprover,
            g.approved?.name ?? "",
            g.approved
              ? {
                  stack: [
                    { image: stampData(), width: 90, alignment: "center", margin: [0, 4, 0, 0] },
                    { text: g.approved.at, alignment: "center", fontSize: 9, italics: true },
                  ],
                }
              : undefined,
          ),
        ],
      },
    ],
  };
}

export function renderGatePassPdf(g: GatePassPdf): Promise<Buffer> {
  return new Promise((resolve, reject) => {
    const doc = printer.createPdfKitDocument(gatePassDefinition(g));
    const chunks: Buffer[] = [];
    doc.on("data", (c: Buffer) => chunks.push(c));
    doc.on("end", () => resolve(Buffer.concat(chunks)));
    doc.on("error", reject);
    doc.end();
  });
}
