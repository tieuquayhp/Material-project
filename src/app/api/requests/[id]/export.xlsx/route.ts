import { NextResponse } from "next/server";
import { loadRequestForExport } from "@/lib/export/load-request";
import { fillTemplate } from "@/lib/excel/fill-template";
import { TemplateError } from "@/lib/excel/ooxml/package";
import { exportFileName, loadTemplate, toExportRequest } from "@/lib/excel/export-request";
import { vi } from "@/lib/i18n/vi";

export const runtime = "nodejs";

const err = (status: number, code: keyof typeof vi.errors) => NextResponse.json({ code, message: vi.errors[code] }, { status });

export async function GET(_req: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const loaded = await loadRequestForExport(id);
  if (loaded === "UNAUTH") return err(401, "NOT_ALLOWED");
  if (!loaded) return err(404, "NOT_ALLOWED");
  const { r, approvals } = loaded;
  const signatures = Object.fromEntries(Object.entries(approvals).map(([k, a]) => [k, a.name]));

  try {
    const { map, bytes } = await loadTemplate(r.form_type);
    const out = await fillTemplate(bytes, map, toExportRequest(r, signatures, Object.keys(map.signatures)));
    const name = exportFileName(r.request_no ?? "chua-co-so", r.request_date);
    return new NextResponse(Buffer.from(out), {
      headers: {
        "Content-Type": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "Content-Disposition": `attachment; filename="${name.replace(/[^\x20-\x7e]/g, "_")}"; filename*=UTF-8''${encodeURIComponent(name)}`,
        "Cache-Control": "no-store",
      },
    });
  } catch (e) {
    if (e instanceof TemplateError) return err(500, e.code as keyof typeof vi.errors);
    if ((e as NodeJS.ErrnoException).code === "ENOENT") return err(500, "TEMPLATE_NOT_FOUND");
    console.error("export failed", e);
    return err(500, "UNKNOWN");
  }
}
