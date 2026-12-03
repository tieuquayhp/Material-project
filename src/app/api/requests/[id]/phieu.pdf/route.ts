import { NextResponse } from "next/server";
import { loadRequestForExport } from "@/lib/export/load-request";
import { toExportRequest } from "@/lib/excel/export-request";
import { renderRequestPdf } from "@/lib/pdf/request-pdf";
import { vi } from "@/lib/i18n/vi";

export const runtime = "nodejs";

const err = (status: number, code: keyof typeof vi.errors) => NextResponse.json({ code, message: vi.errors[code] }, { status });

export async function GET(_req: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const loaded = await loadRequestForExport(id);
  if (loaded === "UNAUTH") return err(401, "NOT_ALLOWED");
  if (!loaded) return err(404, "NOT_ALLOWED");
  const { r, approvals } = loaded;
  try {
    const base = toExportRequest(r, {}, []);
    const pdf = await renderRequestPdf({ ...base, formType: r.form_type, approvals });
    const name = `PDN_${(r.request_no ?? "chua-co-so").replace(/[\\/:*?"<>|\s]+/g, "-")}_${r.request_date.replaceAll("-", "")}.pdf`;
    return new NextResponse(new Uint8Array(pdf), {
      headers: {
        "Content-Type": "application/pdf",
        // inline: mở xem ngay trên trình duyệt/điện thoại, vẫn tải về được
        "Content-Disposition": `inline; filename="${name.replace(/[^\x20-\x7e]/g, "_")}"; filename*=UTF-8''${encodeURIComponent(name)}`,
        "Cache-Control": "no-store",
      },
    });
  } catch (e) {
    console.error("pdf failed", e);
    return err(500, "UNKNOWN");
  }
}
