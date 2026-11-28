import { describe, expect, it } from "vitest";
import { renderRequestPdf, requestPdfDefinition, type PdfRequest } from "@/lib/pdf/request-pdf";

const req = (formType: "steel" | "other", approvals: PdfRequest["approvals"] = {}): PdfRequest => ({
  formType, approvals, requestNo: "149/TV", requestDate: "2026-11-28", companyName: "Tư vấn", projectName: "Nhà máy Nhiệt điện Long Phú 1",
  requesterName: "Nguyễn Văn A", lines: [{ name: "Thép D10", qtyRequested: 100, qtyApproved: 90, barLengthM: 11.7, unitWeight: 0.617 }],
});

describe("PDF phiếu", () => {
  it("xuất được cả 2 loại, có tiếng Việt", async () => {
    for (const t of ["steel", "other"] as const) {
      const buf = await renderRequestPdf(req(t, { chi_huy_truong: { name: "Lê Văn C", at: "2026-11-29T03:00:00Z" } }));
      expect(buf.subarray(0, 5).toString()).toBe("%PDF-");
      expect(buf.length).toBeGreaterThan(5000);
    }
  });

  it("chỉ đóng dấu ở ô ký của người đã duyệt", () => {
    const json = JSON.stringify(requestPdfDefinition(req("other", { bdh_vat_tu: { name: "Phạm Văn D", at: "2026-11-30T03:00:00Z" } })).content);
    expect(json.match(/data:image\/png/g)).toHaveLength(1);
    expect(json).toContain("Ngày 30/11/2026");
    expect(json).toContain("Phạm Văn D");
  });
});
