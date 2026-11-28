import { NextResponse } from "next/server";
import { supabaseServer } from "@/lib/supabase/server";
import { fillTemplate } from "@/lib/excel/fill-template";
import { TemplateError } from "@/lib/excel/ooxml/package";
import { exportFileName, loadTemplate, toExportRequest, type DbRequest } from "@/lib/excel/export-request";
import { vi } from "@/lib/i18n/vi";

export const runtime = "nodejs";

const err = (status: number, code: keyof typeof vi.errors) => NextResponse.json({ code, message: vi.errors[code] }, { status });

export async function GET(_req: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const sb = await supabaseServer();
  const { data: auth } = await sb.auth.getUser();
  if (!auth.user) return err(401, "NOT_ALLOWED");

  // RLS: chỉ đọc được phiếu trong phạm vi công ty của người dùng
  const { data: r } = await sb.from("requests").select("*, companies(name), work_items(name), request_lines(*)").eq("id", id).single();
  if (!r) return err(404, "NOT_ALLOWED");

  // tên người ký: người duyệt cuối cùng của mỗi bước có khoá chữ ký
  const signatures: Record<string, string> = {};
  if (r.workflow_id) {
    const [{ data: steps }, { data: acts }] = await Promise.all([
      sb.from("approval_steps").select("step_order, signature_key").eq("workflow_id", r.workflow_id),
      sb.from("approval_actions").select("step_order, actor_id, action, at").eq("request_id", id).in("action", ["approve", "comment"]).order("at"),
    ]);
    const ids = Array.from(new Set((acts ?? []).map((a) => a.actor_id)));
    const { data: people } = ids.length ? await sb.from("profiles").select("id, full_name").in("id", ids) : { data: [] };
    const nameOf = new Map((people ?? []).map((p) => [p.id, p.full_name as string]));
    for (const a of acts ?? []) {
      const key = steps?.find((s) => s.step_order === a.step_order)?.signature_key;
      if (key) signatures[key] = nameOf.get(a.actor_id) ?? "";
    }
  }

  try {
    const { map, bytes } = await loadTemplate(r.form_type);
    const out = await fillTemplate(bytes, map, toExportRequest(r as DbRequest, signatures, Object.keys(map.signatures)));
    const name = exportFileName(r.request_no, r.request_date);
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
