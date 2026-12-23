import { notFound } from "next/navigation";
import { supabaseServer } from "@/lib/supabase/server";
import { can, canWriteFor, getMe, isAdmin } from "@/lib/data";
import { NoAccess } from "@/components/no-access";
import { formatDate, formatNumber } from "@/lib/format";
import { vi } from "@/lib/i18n/vi";
import { Icon } from "@/components/icons";
import { Alert, Card, PageHeader, SectionTitle, StatusBadge } from "@/components/ui";
import { RequestActions } from "@/components/request-actions";
import { RequestNumberBox } from "@/components/request-number-box";
import { AttachmentsPanel } from "@/components/attachments-panel";
import { ATTACHMENT_COLS, type Attachment } from "@/lib/attachments";
import { PO_SELECT, type PoRow } from "@/lib/po-data";
import { RequestOrders } from "@/components/request-orders";
import { cumulativeNote, withCumulative } from "@/lib/cumulative";
import { LimitMeter, Verdict } from "@/components/volume-bar";
import { verdictOf, type LimitLine } from "@/lib/volume-limit";

type Line = {
  id: string;
  line_no: number;
  name: string;
  unit: string;
  qty_requested: number | null;
  qty_approved: number | null;
  material_id: string | null;
  spec_text: string;
  purpose: string;
  needed_date: string | null;
  kg_requested: number | null;
  kg_approved: number | null;
  bar_length_m: number | null;
  unit_weight: number | null;
  prev_qty: number | null;
  prev_pcs: number | null;
  prev_kg: number | null;
};
type Step = {
  step_order: number;
  name: string;
  can_edit_approved_qty: boolean;
  comment_only: boolean;
};
type Action = {
  id: number;
  step_name: string | null;
  action: string;
  comment: string;
  at: string;
  actor_id: string;
};

const actionLabel: Record<string, string> = {
  submit: "Gửi duyệt",
  approve: "Duyệt",
  return: "Trả lại",
  comment: "Cho ý kiến",
  reassign: "Chuyển người duyệt",
};

export default async function RequestDetailPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const sb = await supabaseServer();
  const [me, { data: r }, { data: actions }, { data: isApprover }, { data: files }, { data: pos }] =
    await Promise.all([
      getMe(),
      sb
        .from("requests")
        .select("*, companies(name, number_suffix), work_items(name), request_lines(*)")
        .eq("id", id)
        .order("line_no", { referencedTable: "request_lines" })
        .single(),
      sb
        .from("approval_actions")
        .select("id, step_name, action, comment, at, actor_id")
        .eq("request_id", id)
        .order("at"),
      sb.rpc("is_current_approver", { p_request: id }),
      sb
        .from("attachments")
        .select(ATTACHMENT_COLS)
        .eq("request_id", id)
        .is("removed_at", null)
        .order("created_at"),
      sb.from("purchase_orders").select(PO_SELECT).eq("request_id", id).order("order_date"),
    ]);
  if (!r) notFound();
  const acts = (actions ?? []) as Action[];
  const steel = r.form_type === "steel";
  const lines = await withCumulative(sb, r.id, r.status, steel, (r.request_lines ?? []) as Line[]);

  // Khối lượng được duyệt = KL hợp đồng với CĐT của vật tư; đã cấp = lũy kế kỳ trước; kỳ này = số duyệt (hoặc số đề nghị)
  const matIds = Array.from(new Set(lines.map((l) => l.material_id).filter((x): x is string => !!x)));
  const { data: limRows } = matIds.length
    ? await sb.from("materials").select("id, qty_owner_contract").in("id", matIds).not("qty_owner_contract", "is", null)
    : { data: [] as { id: string; qty_owner_contract: number }[] };
  const limOf = new Map((limRows ?? []).map((m) => [m.id as string, Number(m.qty_owner_contract)]));
  const limitLine = (l: Line): LimitLine | null => {
    const lim = l.material_id ? limOf.get(l.material_id) : undefined;
    if (!lim || lim <= 0 || steel || l.prev_qty == null) return null;
    return { name: l.name, unit: l.unit, had: Number(l.prev_qty), now: Number(l.qty_approved ?? l.qty_requested ?? 0), lim };
  };
  const limited = lines.map(limitLine);
  const limitedAll = limited.filter((x): x is LimitLine => !!x);
  const verdict = limitedAll.length ? verdictOf(limitedAll, (n) => formatNumber(Math.round(n * 10) / 10)) : null;

  const [{ data: steps }, { data: people }] = await Promise.all([
    r.workflow_id
      ? sb
          .from("approval_steps")
          .select("step_order, name, can_edit_approved_qty, comment_only")
          .eq("workflow_id", r.workflow_id)
          .order("step_order")
      : Promise.resolve({ data: [] as Step[] }),
    acts.length
      ? sb
          .from("profiles")
          .select("id, full_name")
          .in("id", Array.from(new Set(acts.map((a) => a.actor_id))))
      : Promise.resolve({ data: [] as { id: string; full_name: string }[] }),
  ]);
  const stepList = (steps ?? []) as Step[];
  const current = stepList.find((s) => s.step_order === r.current_step_order) ?? null;
  const nameOf = new Map((people ?? []).map((p) => [p.id, p.full_name]));
  const isDraft = r.status === "draft";
  const canWrite = canWriteFor(me, "requests", r.company_id);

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

  const unitOf = (l: Line) => (steel ? "cây" : l.unit);
  const subline = (l: Line) =>
    [l.spec_text, l.purpose, l.needed_date && `Cần ngày ${formatDate(l.needed_date)}`]
      .filter(Boolean)
      .join(" · ");

  if (!can(me, "requests.view") && !isApprover) return <NoAccess what="phiếu đề nghị" />;
  return (
    <section className="flex flex-col gap-4">
      <PageHeader
        title={<span className="num">Phiếu {r.request_no ?? "chưa có số"}</span>}
        back={{ href: "/phieu", label: "Danh sách phiếu" }}
      >
        <StatusBadge status={r.status} label={vi.status[r.status as keyof typeof vi.status]} />
      </PageHeader>

      {r.status === "draft" && r.return_reason && (
        <Alert tone="warn">
          <b>Bị trả lại:</b> {r.return_reason}
        </Alert>
      )}
      {r.status === "in_review" && current && (
        <p className="text-sm text-[var(--muted)]">
          Đang ở bước{" "}
          <span className="num">
            {current.step_order}/{stepList.length}
          </span>
          : <b className="text-[var(--fg)]">{current.name}</b>
        </p>
      )}

      <RequestActions
        id={r.id}
        status={r.status}
        canEdit={isDraft && !!canWrite}
        canSubmit={isDraft && !!canWrite}
        canDelete={isAdmin(me)}
        canCancel={!!canWrite && ["draft", "in_review", "approved"].includes(r.status)}
        approver={
          isApprover
            ? {
                stepName: current?.name ?? "",
                editQty: !!current?.can_edit_approved_qty,
                commentOnly: !!current?.comment_only,
              }
            : null
        }
        lines={lines.map((l) => ({
          id: l.id,
          name: l.name,
          unit: unitOf(l),
          qtyRequested: l.qty_requested,
          qtyApproved: l.qty_approved,
        }))}
      />

      {can(me, "requests.number") && ["approved", "ordered", "delivered"].includes(r.status) && (
        <RequestNumberBox
          id={r.id}
          currentNo={r.request_no}
          currentSeq={r.request_no_seq ? `${r.request_no_seq}${r.request_no_variant ?? ""}` : ""}
          currentDate={r.request_date}
          suffix={(r.companies as { number_suffix?: string | null } | null)?.number_suffix ?? ""}
        />
      )}
      {!r.request_no && ["approved", "ordered", "delivered"].includes(r.status) && !can(me, "requests.number") && (
        <Alert tone="warn">Phiếu đã duyệt xong, đang chờ nhân viên vật tư Ban điều hành vào số và ngày.</Alert>
      )}

      <div className="grid grid-cols-1 gap-4 lg:grid-cols-3">
        <div className="flex min-w-0 flex-col gap-4 lg:col-span-2">
          <Card>
            <SectionTitle>Thông tin phiếu</SectionTitle>
            <dl className="grid grid-cols-1 gap-x-6 gap-y-3 text-sm sm:grid-cols-2">
              {info
                .filter(([, v]) => v)
                .map(([k, v]) => (
                  <div key={k} className={k === "Ghi chú" ? "sm:col-span-2" : undefined}>
                    <dt className="text-xs text-[var(--muted)]">{k}</dt>
                    <dd className="mt-0.5 min-w-0 font-medium break-words">{v}</dd>
                  </div>
                ))}
            </dl>
          </Card>

          {verdict && <Verdict {...verdict} />}

          <Card flush>
            <div className="flex items-center justify-between border-b border-[var(--line)] px-4 py-3">
              <h2 className="text-base font-semibold">Vật tư</h2>
              <span className="text-xs text-[var(--muted)]">{lines.length} dòng</span>
            </div>
            {/* Máy tính: bảng; điện thoại: từng thẻ */}
            <div className="hidden overflow-x-auto sm:block">
              <table className="num w-full text-sm">
                <thead className="bg-[var(--surface-2)] text-xs text-[var(--muted)]">
                  <tr>
                    <th scope="col" className="w-10 px-4 py-2 text-left font-semibold">
                      TT
                    </th>
                    <th scope="col" className="px-2 py-2 text-left font-semibold">
                      Tên vật tư
                    </th>
                    <th scope="col" className="px-2 py-2 text-left font-semibold">
                      ĐVT
                    </th>
                    <th scope="col" className="px-2 py-2 text-right font-semibold">
                      Yêu cầu
                    </th>
                    <th scope="col" className="px-4 py-2 text-right font-semibold">
                      Duyệt
                    </th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-[var(--line)]">
                  {lines.map((l) => (
                    <tr key={l.id} className="align-top">
                      <td className="px-4 py-2.5 text-[var(--muted)]">{l.line_no}</td>
                      <td className="px-2 py-2.5">
                        <p className="font-medium">{l.name}</p>
                        {subline(l) && <p className="text-xs text-[var(--muted)]">{subline(l)}</p>}
                        {cumulativeNote(l, steel, unitOf(l)) && (
                          <p className="text-xs text-[var(--muted)]">
                            {cumulativeNote(l, steel, unitOf(l))}
                          </p>
                        )}
                        {limited[lines.indexOf(l)] && (
                          <div className="mt-2 max-w-sm">
                            <LimitMeter line={limited[lines.indexOf(l)]!} />
                          </div>
                        )}
                      </td>
                      <td className="px-2 py-2.5 text-[var(--muted)]">{unitOf(l)}</td>
                      <td className="px-2 py-2.5 text-right">
                        <b>{formatNumber(l.qty_requested)}</b>
                        {steel && l.kg_requested != null && (
                          <p className="text-xs text-[var(--muted)]">
                            {formatNumber(l.kg_requested)} kg
                          </p>
                        )}
                      </td>
                      <td className="px-4 py-2.5 text-right">
                        {l.qty_approved != null ? (
                          <>
                            <b
                              className={
                                l.qty_requested != null && l.qty_approved < l.qty_requested
                                  ? "text-amber-700 dark:text-amber-300"
                                  : undefined
                              }
                            >
                              {formatNumber(l.qty_approved)}
                            </b>
                            {steel && l.kg_approved != null && (
                              <p className="text-xs text-[var(--muted)]">
                                {formatNumber(l.kg_approved)} kg
                              </p>
                            )}
                          </>
                        ) : (
                          <span className="text-[var(--muted)]">–</span>
                        )}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            <ol className="divide-y divide-[var(--line)] sm:hidden">
              {lines.map((l) => (
                <li key={l.id} className="num flex flex-col gap-1 px-4 py-3 text-sm">
                  <p className="font-semibold">
                    {l.line_no}. {l.name}
                  </p>
                  <p className="text-[var(--muted)]">
                    Yêu cầu: <b className="text-[var(--fg)]">{formatNumber(l.qty_requested)}</b>{" "}
                    {unitOf(l)}
                    {steel && l.kg_requested != null && <> = {formatNumber(l.kg_requested)} kg</>}
                    {l.qty_approved != null && (
                      <>
                        {" "}
                        · Duyệt: <b className="text-[var(--fg)]">{formatNumber(l.qty_approved)}</b>
                        {steel && l.kg_approved != null && <> ({formatNumber(l.kg_approved)} kg)</>}
                      </>
                    )}
                  </p>
                  {cumulativeNote(l, steel, unitOf(l)) && (
                    <p className="text-xs text-[var(--muted)]">
                      {cumulativeNote(l, steel, unitOf(l))}
                    </p>
                  )}
                  {subline(l) && <p className="text-xs text-[var(--muted)]">{subline(l)}</p>}
                  {limited[lines.indexOf(l)] && (
                    <div className="mt-1.5">
                      <LimitMeter line={limited[lines.indexOf(l)]!} />
                    </div>
                  )}
                </li>
              ))}
            </ol>
          </Card>

          <RequestOrders
            requestId={r.id}
            orders={(pos ?? []) as unknown as PoRow[]}
            canOrder={!!canWrite && ["approved", "ordered", "delivered"].includes(r.status)}
            lines={lines.map((l) => ({
              id: l.id,
              line_no: l.line_no,
              name: l.name,
              unit: unitOf(l),
              cap: l.qty_approved ?? l.qty_requested,
            }))}
          />

          <AttachmentsPanel
            requestId={r.id}
            legacyId={r.legacy_id}
            items={(files ?? []) as Attachment[]}
            canWrite={!!canWrite && r.status !== "cancelled"}
          />
        </div>

        <div className="flex min-w-0 flex-col gap-4">
          {stepList.length > 0 && (
            <Card>
              <SectionTitle
                aside={
                  r.status === "in_review" && current
                    ? `Bước ${current.step_order}/${stepList.length}`
                    : undefined
                }
              >
                Quy trình duyệt
              </SectionTitle>
              <ol className="flex flex-col">
                {stepList.map((s, i) => {
                  const done =
                    r.status !== "draft" &&
                    r.status !== "cancelled" &&
                    (r.current_step_order == null || s.step_order < r.current_step_order);
                  const now = r.status === "in_review" && s.step_order === r.current_step_order;
                  const last = i === stepList.length - 1;
                  return (
                    <li
                      key={s.step_order}
                      aria-current={now ? "step" : undefined}
                      className="relative flex gap-3 pb-4 last:pb-0"
                    >
                      {!last && (
                        <span
                          className={`absolute top-7 left-[13px] h-[calc(100%-1.75rem)] w-0.5 ${done ? "bg-emerald-500" : "bg-[var(--line)]"}`}
                          aria-hidden="true"
                        />
                      )}
                      <span
                        className={`relative grid size-7 shrink-0 place-items-center rounded-full border-2 text-xs font-bold ${
                          done
                            ? "border-emerald-500 bg-emerald-500 text-white"
                            : now
                              ? "border-amber-500 bg-amber-500/15 text-amber-800 dark:text-amber-300"
                              : "border-[var(--line)] text-[var(--muted)]"
                        }`}
                      >
                        {done ? <Icon name="check" className="size-3.5" /> : s.step_order}
                      </span>
                      <div className="min-w-0 pt-0.5 text-sm">
                        <p
                          className={
                            now ? "font-semibold" : done ? "font-medium" : "text-[var(--muted)]"
                          }
                        >
                          {s.name}
                        </p>
                        <p className="text-xs text-[var(--muted)]">
                          {done ? "Đã xong" : now ? "Đang chờ duyệt" : "Chưa tới"}
                        </p>
                      </div>
                    </li>
                  );
                })}
              </ol>
            </Card>
          )}

          <Card>
            <SectionTitle>Lịch sử</SectionTitle>
            {acts.length === 0 ? (
              <p className="text-sm text-[var(--muted)]">Chưa có thao tác duyệt.</p>
            ) : (
              <ol className="flex flex-col gap-3 text-sm">
                {acts.map((a) => (
                  <li key={a.id} className="border-l-2 border-[var(--line)] pl-3">
                    <p>
                      <b>{actionLabel[a.action] ?? a.action}</b>
                      {a.step_name ? ` · ${a.step_name}` : ""}
                    </p>
                    <p className="num text-xs text-[var(--muted)]">
                      {nameOf.get(a.actor_id) ?? "—"} ·{" "}
                      {new Date(a.at).toLocaleString("vi-VN", {
                        timeZone: "Asia/Ho_Chi_Minh",
                        dateStyle: "short",
                        timeStyle: "short",
                      })}
                    </p>
                    {a.comment && (
                      <p className="mt-1 rounded-md bg-[var(--surface-2)] px-2 py-1">
                        “{a.comment}”
                      </p>
                    )}
                  </li>
                ))}
              </ol>
            )}
          </Card>
        </div>
      </div>
    </section>
  );
}
