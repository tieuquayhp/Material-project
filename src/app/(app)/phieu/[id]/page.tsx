import Link from "next/link";
import { notFound } from "next/navigation";
import { supabaseServer } from "@/lib/supabase/server";
import { can, getMe } from "@/lib/data";
import { formatDate, formatNumber } from "@/lib/format";
import { vi } from "@/lib/i18n/vi";
import { Card, StatusBadge } from "@/components/ui";
import { RequestActions } from "@/components/request-actions";

type Line = {
  id: string; line_no: number; name: string; unit: string; qty_requested: number | null; qty_approved: number | null;
  spec_text: string; purpose: string; needed_date: string | null; kg_requested: number | null; kg_approved: number | null;
  bar_length_m: number | null; unit_weight: number | null; prev_pcs: number | null; prev_kg: number | null;
};
type Step = { step_order: number; name: string; can_edit_approved_qty: boolean; comment_only: boolean };
type Action = { id: number; step_name: string | null; action: string; comment: string; at: string; actor_id: string };

const actionLabel: Record<string, string> = { submit: "Gửi duyệt", approve: "Duyệt", return: "Trả lại", comment: "Cho ý kiến", reassign: "Chuyển người duyệt" };

export default async function RequestDetailPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const sb = await supabaseServer();
  const [me, { data: r }, { data: actions }, { data: isApprover }] = await Promise.all([
    getMe(),
    sb.from("requests").select("*, companies(name), work_items(name), request_lines(*)").eq("id", id)
      .order("line_no", { referencedTable: "request_lines" }).single(),
    sb.from("approval_actions").select("id, step_name, action, comment, at, actor_id").eq("request_id", id).order("at"),
    sb.rpc("is_current_approver", { p_request: id }),
  ]);
  if (!r) notFound();
  const lines = (r.request_lines ?? []) as Line[];
  const acts = (actions ?? []) as Action[];
  const steel = r.form_type === "steel";

  const [{ data: steps }, { data: people }] = await Promise.all([
    r.workflow_id
      ? sb.from("approval_steps").select("step_order, name, can_edit_approved_qty, comment_only").eq("workflow_id", r.workflow_id).order("step_order")
      : Promise.resolve({ data: [] as Step[] }),
    acts.length
      ? sb.from("profiles").select("id, full_name").in("id", Array.from(new Set(acts.map((a) => a.actor_id))))
      : Promise.resolve({ data: [] as { id: string; full_name: string }[] }),
  ]);
  const stepList = (steps ?? []) as Step[];
  const current = stepList.find((s) => s.step_order === r.current_step_order) ?? null;
  const nameOf = new Map((people ?? []).map((p) => [p.id, p.full_name]));
  const isDraft = r.status === "draft";
  const canWrite = can(me, "requester") && (me?.roles.includes("admin") || me?.companyId === r.company_id);

  const info: [string, string][] = [
    ["Công ty", (r.companies as { name: string } | null)?.name ?? ""],
    ["Loại phiếu", vi.formType[r.form_type as keyof typeof vi.formType]],
    ["Ngày đề nghị", formatDate(r.request_date)],
    ["Đợt", r.round_label],
    [steel ? "Gói thầu" : "Hạng mục", (r.work_items as { name: string } | null)?.name ?? ""],
    ["Người đề nghị", [r.requester_name, r.requester_position].filter(Boolean).join(" · ")],
    ["Nơi giao", r.delivery_place],
    ["Người nhận", r.receiver_name],
    ["Ngày dự kiến", formatDate(r.expected_date)],
    ["Ngày giao", formatDate(r.delivered_date)],
    ["Ghi chú", r.note],
  ];

  return (
    <section className="flex flex-col gap-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <Link href="/phieu" className="text-sm text-[var(--muted)]">‹ Danh sách</Link>
          <h1 className="text-xl font-bold">Phiếu {r.request_no}</h1>
        </div>
        <StatusBadge status={r.status} label={vi.status[r.status as keyof typeof vi.status]} />
      </div>

      {r.status === "draft" && r.return_reason && (
        <p className="rounded-lg bg-amber-500/10 px-3 py-2 text-sm text-amber-800 dark:text-amber-300">Bị trả lại: {r.return_reason}</p>
      )}
      {r.status === "in_review" && current && (
        <p className="text-sm">Đang ở bước {current.step_order}/{stepList.length}: <b>{current.name}</b></p>
      )}

      <RequestActions
        id={r.id}
        status={r.status}
        canEdit={isDraft && !!canWrite}
        canSubmit={isDraft && !!canWrite}
        canCancel={!!canWrite && ["draft", "in_review", "approved"].includes(r.status)}
        approver={isApprover ? { stepName: current?.name ?? "", editQty: !!current?.can_edit_approved_qty, commentOnly: !!current?.comment_only } : null}
        lines={lines.map((l) => ({ id: l.id, name: l.name, unit: steel ? "cây" : l.unit, qtyRequested: l.qty_requested, qtyApproved: l.qty_approved }))}
      />

      <Card>
        <dl className="grid grid-cols-1 gap-x-4 gap-y-2 text-sm sm:grid-cols-2">
          {info.filter(([, v]) => v).map(([k, v]) => (
            <div key={k} className="flex gap-2">
              <dt className="w-28 shrink-0 text-[var(--muted)]">{k}</dt>
              <dd className="min-w-0 break-words">{v}</dd>
            </div>
          ))}
        </dl>
      </Card>

      <Card>
        <h2 className="mb-2 font-semibold">Vật tư ({lines.length} dòng)</h2>
        <ol className="flex flex-col divide-y divide-[var(--line)]">
          {lines.map((l) => (
            <li key={l.id} className="py-2 text-sm">
              <p className="font-semibold">{l.line_no}. {l.name}</p>
              <p className="text-[var(--muted)]">
                Yêu cầu: <b className="text-[var(--fg)]">{formatNumber(l.qty_requested)}</b> {steel ? "cây" : l.unit}
                {steel && l.kg_requested != null && <> = {formatNumber(l.kg_requested)} kg</>}
                {l.qty_approved != null && <> · Duyệt: <b className="text-[var(--fg)]">{formatNumber(l.qty_approved)}</b>{steel && l.kg_approved != null && <> ({formatNumber(l.kg_approved)} kg)</>}</>}
              </p>
              {steel && (l.prev_pcs != null || l.prev_kg != null) && (
                <p className="text-xs text-[var(--muted)]">Luỹ kế kỳ trước: {formatNumber(l.prev_pcs)} cây / {formatNumber(l.prev_kg)} kg</p>
              )}
              {[l.spec_text, l.purpose, l.needed_date && `Cần ngày ${formatDate(l.needed_date)}`].filter(Boolean).length > 0 && (
                <p className="text-xs text-[var(--muted)]">{[l.spec_text, l.purpose, l.needed_date && `Cần ngày ${formatDate(l.needed_date)}`].filter(Boolean).join(" · ")}</p>
              )}
            </li>
          ))}
        </ol>
      </Card>

      {stepList.length > 0 && (
        <Card>
          <h2 className="mb-2 font-semibold">Quy trình duyệt</h2>
          <ol className="flex flex-col gap-1 text-sm">
            {stepList.map((s) => {
              const done = r.status !== "draft" && (r.current_step_order == null || s.step_order < r.current_step_order);
              const now = r.status === "in_review" && s.step_order === r.current_step_order;
              return (
                <li key={s.step_order} className={now ? "font-semibold" : done ? "" : "text-[var(--muted)]"}>
                  {done ? "✓" : now ? "●" : "○"} {s.step_order}. {s.name}
                </li>
              );
            })}
          </ol>
        </Card>
      )}

      <Card>
        <h2 className="mb-2 font-semibold">Lịch sử</h2>
        {acts.length === 0 ? (
          <p className="text-sm text-[var(--muted)]">Chưa có thao tác duyệt.</p>
        ) : (
          <ul className="flex flex-col gap-2 text-sm">
            {acts.map((a) => (
              <li key={a.id}>
                <b>{actionLabel[a.action] ?? a.action}</b>{a.step_name ? ` · ${a.step_name}` : ""} · {nameOf.get(a.actor_id) ?? "—"}
                <span className="text-xs text-[var(--muted)]"> · {new Date(a.at).toLocaleString("vi-VN", { timeZone: "Asia/Ho_Chi_Minh" })}</span>
                {a.comment && <p className="text-[var(--muted)]">“{a.comment}”</p>}
              </li>
            ))}
          </ul>
        )}
      </Card>
    </section>
  );
}
