import "server-only";
import { supabaseServer } from "@/lib/supabase/server";
import type { DbRequest } from "@/lib/excel/export-request";
import type { Approval } from "@/lib/pdf/request-pdf";
import { withCumulative } from "@/lib/cumulative";

export type LoadedRequest = DbRequest & { id: string; form_type: "steel" | "other"; workflow_id: string | null };

/** Đọc phiếu (theo RLS của người dùng) + người đã duyệt theo khoá chữ ký của từng bước. */
export async function loadRequestForExport(id: string): Promise<{ r: LoadedRequest; approvals: Record<string, Approval> } | "UNAUTH" | null> {
  const sb = await supabaseServer();
  const { data: auth } = await sb.auth.getUser();
  if (!auth.user) return "UNAUTH";
  const { data: r } = await sb.from("requests").select("*, companies(name), work_items(name), request_lines(*)").eq("id", id).single();
  if (!r) return null;
  // phiếu nháp chưa chụp lũy kế: tính tạm để bản in có cột lũy kế
  r.request_lines = await withCumulative(sb, r.id, r.status, r.form_type === "steel", r.request_lines ?? []);

  const approvals: Record<string, Approval> = {};
  if (r.workflow_id) {
    const [{ data: steps }, { data: acts }] = await Promise.all([
      sb.from("approval_steps").select("step_order, signature_key").eq("workflow_id", r.workflow_id),
      sb.from("approval_actions").select("step_order, actor_id, action, comment, at").eq("request_id", id).order("at"),
    ]);
    const ids = Array.from(new Set((acts ?? []).map((a) => a.actor_id)));
    const { data: people } = ids.length ? await sb.from("profiles").select("id, full_name").in("id", ids) : { data: [] };
    const nameOf = new Map((people ?? []).map((p) => [p.id, p.full_name as string]));
    for (const a of acts ?? []) {
      // bị trả lại → các lượt duyệt của vòng cũ không còn hiệu lực
      if (a.action === "return") { for (const k of Object.keys(approvals)) delete approvals[k]; continue; }
      const key = steps?.find((s) => s.step_order === a.step_order)?.signature_key;
      if (!key) continue;
      if (a.action === "approve" || a.action === "comment") approvals[key] = { name: nameOf.get(a.actor_id) ?? "", at: a.at, comment: a.comment || undefined };
    }
  }
  return { r: r as LoadedRequest, approvals };
}
