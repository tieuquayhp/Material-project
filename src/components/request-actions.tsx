"use client";
import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { approveStep, cancelRequest, returnRequest, submitRequest } from "@/lib/actions/requests";
import type { ActionResult } from "@/lib/actions/result";
import { vi } from "@/lib/i18n/vi";
import { Alert, Button, Card, LinkButton, inputCls } from "@/components/ui";

type LineQty = { id: string; name: string; unit: string; qtyRequested: number | null; qtyApproved: number | null };

export function RequestActions(p: {
  id: string;
  status: string;
  canEdit: boolean;
  canSubmit: boolean;
  canCancel: boolean;
  approver: { stepName: string; editQty: boolean; commentOnly: boolean } | null;
  lines: LineQty[];
}) {
  const router = useRouter();
  const [pending, start] = useTransition();
  const [msg, setMsg] = useState<{ tone: "error" | "ok"; text: string } | null>(null);
  const [comment, setComment] = useState("");
  const [mode, setMode] = useState<"approve" | "return" | "cancel" | null>(null);
  const [qty, setQty] = useState<Record<string, string>>(() =>
    Object.fromEntries(p.lines.map((l) => [l.id, String(l.qtyApproved ?? l.qtyRequested ?? "")])),
  );

  const run = (fn: () => Promise<ActionResult<unknown>>, okText: string) =>
    start(async () => {
      const res = await fn();
      if (res.ok) {
        setMsg({ tone: "ok", text: okText });
        setMode(null);
        setComment("");
        router.refresh();
      } else setMsg({ tone: "error", text: res.message ?? vi.errors[res.code as keyof typeof vi.errors] ?? vi.errors.UNKNOWN });
    });

  const changedQty = () => {
    const out: Record<string, number> = {};
    for (const l of p.lines) {
      const v = qty[l.id];
      if (v === "" || v == null) continue;
      const n = Number(v);
      if (n !== (l.qtyApproved ?? l.qtyRequested)) out[l.id] = n;
    }
    return out;
  };

  return (
    <div className="flex flex-col gap-2">
      <div className="flex flex-wrap gap-2">
        {p.canEdit && <LinkButton href={`/phieu/${p.id}/sua`}>Sửa</LinkButton>}
        {p.canSubmit && (
          <Button variant="primary" disabled={pending} onClick={() => run(() => submitRequest(p.id), "Đã gửi duyệt")}>Gửi duyệt</Button>
        )}
        {p.approver && (
          <>
            <Button variant="primary" disabled={pending} onClick={() => setMode(mode === "approve" ? null : "approve")}>
              {p.approver.commentOnly ? "Cho ý kiến" : "Duyệt"}
            </Button>
            <Button disabled={pending} onClick={() => setMode(mode === "return" ? null : "return")}>Trả lại</Button>
          </>
        )}
        <a href={`/api/requests/${p.id}/phieu.pdf`} target="_blank" rel="noopener" className="inline-flex min-h-10 items-center rounded-lg border border-[var(--line)] bg-[var(--surface)] px-4 py-2 text-sm font-semibold">
          Xuất PDF
        </a>
        {p.canCancel && (
          <Button variant="danger" disabled={pending} onClick={() => setMode(mode === "cancel" ? null : "cancel")}>Huỷ phiếu</Button>
        )}
      </div>

      {msg && <Alert tone={msg.tone}>{msg.text}</Alert>}

      {mode && (
        <Card className="flex flex-col gap-3">
          <h2 className="font-semibold">
            {mode === "approve" ? `${p.approver?.commentOnly ? "Cho ý kiến" : "Duyệt"} · ${p.approver?.stepName}` : mode === "return" ? "Trả lại phiếu" : "Huỷ phiếu"}
          </h2>
          {mode === "approve" && p.approver?.editQty && (
            <div className="flex flex-col gap-2">
              <p className="text-xs text-[var(--muted)]">Số lượng duyệt (không lớn hơn số yêu cầu)</p>
              {p.lines.map((l) => (
                <label key={l.id} className="flex items-center gap-2 text-sm">
                  <span className="min-w-0 flex-1 truncate">{l.name}</span>
                  <span className="text-xs text-[var(--muted)]">YC {l.qtyRequested ?? "—"}</span>
                  <input
                    type="number" inputMode="decimal" min={0} max={l.qtyRequested ?? undefined} step="any"
                    className={`${inputCls} w-24`} value={qty[l.id] ?? ""}
                    onChange={(e) => setQty({ ...qty, [l.id]: e.target.value })}
                    aria-label={`Số duyệt ${l.name}`}
                  />
                  <span className="w-10 text-xs">{l.unit}</span>
                </label>
              ))}
            </div>
          )}
          <textarea
            className={inputCls} rows={3} value={comment} onChange={(e) => setComment(e.target.value)}
            placeholder={mode === "approve" ? "Ý kiến (không bắt buộc)" : "Lý do (bắt buộc)"}
            aria-label="Ý kiến"
          />
          <div className="flex gap-2">
            <Button
              variant={mode === "approve" ? "primary" : "danger"}
              disabled={pending || (mode !== "approve" && !comment.trim())}
              onClick={() => {
                if (mode === "approve") {
                  const over = p.lines.find((l) => l.qtyRequested != null && Number(qty[l.id]) > l.qtyRequested);
                  if (p.approver?.editQty && over) return setMsg({ tone: "error", text: vi.errors.QTY_EXCEEDS_REQUESTED });
                  run(() => approveStep(p.id, comment, p.approver?.editQty ? changedQty() : null), "Đã duyệt");
                } else if (mode === "return") run(() => returnRequest(p.id, comment), "Đã trả lại phiếu");
                else run(() => cancelRequest(p.id, comment), "Đã huỷ phiếu");
              }}
            >
              Xác nhận
            </Button>
            <Button disabled={pending} onClick={() => setMode(null)}>Đóng</Button>
          </div>
        </Card>
      )}
    </div>
  );
}
