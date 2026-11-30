"use client";
import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { approveStep, cancelRequest, deleteRequest, returnRequest, submitRequest } from "@/lib/actions/requests";
import type { ActionResult } from "@/lib/actions/result";
import { vi } from "@/lib/i18n/vi";
import { Icon } from "@/components/icons";
import { ConfirmDelete } from "@/components/confirm-delete";
import { Alert, Button, Card, Field, LinkButton, buttonCls, inputCls } from "@/components/ui";

type LineQty = {
  id: string;
  name: string;
  unit: string;
  qtyRequested: number | null;
  qtyApproved: number | null;
};

export function RequestActions(p: {
  id: string;
  status: string;
  canEdit: boolean;
  canSubmit: boolean;
  canCancel: boolean;
  canDelete?: boolean;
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
      } else
        setMsg({
          tone: "error",
          text: res.message ?? vi.errors[res.code as keyof typeof vi.errors] ?? vi.errors.UNKNOWN,
        });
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

  const title =
    mode === "approve"
      ? `${p.approver?.commentOnly ? "Cho ý kiến" : "Duyệt"} · ${p.approver?.stepName}`
      : mode === "return"
        ? "Trả lại phiếu"
        : "Huỷ phiếu";
  const needReason = mode !== "approve";

  return (
    <div className="flex flex-col gap-3">
      <div className="flex flex-wrap gap-2">
        {p.approver && (
          <>
            <Button
              variant="primary"
              icon={p.approver.commentOnly ? "message" : "check"}
              disabled={pending}
              aria-expanded={mode === "approve"}
              onClick={() => setMode(mode === "approve" ? null : "approve")}
            >
              {p.approver.commentOnly ? "Cho ý kiến" : "Duyệt"}
            </Button>
            <Button
              icon="undo"
              disabled={pending}
              aria-expanded={mode === "return"}
              onClick={() => setMode(mode === "return" ? null : "return")}
            >
              Trả lại
            </Button>
          </>
        )}
        {p.canSubmit && (
          <Button
            variant="primary"
            icon="send"
            disabled={pending}
            aria-busy={pending}
            onClick={() => run(() => submitRequest(p.id), "Đã gửi duyệt")}
          >
            {pending ? "Đang gửi…" : "Gửi duyệt"}
          </Button>
        )}
        {p.canEdit && (
          <LinkButton href={`/phieu/${p.id}/sua`} icon="pencil">
            Sửa
          </LinkButton>
        )}
        <a
          href={`/api/requests/${p.id}/phieu.pdf`}
          target="_blank"
          rel="noopener"
          className={buttonCls("ghost")}
        >
          <Icon name="download" /> Xuất PDF
        </a>
        {p.canCancel && (
          <Button
            variant="danger"
            icon="ban"
            className="sm:ml-auto"
            disabled={pending}
            aria-expanded={mode === "cancel"}
            onClick={() => setMode(mode === "cancel" ? null : "cancel")}
          >
            Huỷ phiếu
          </Button>
        )}
      </div>

      {p.canDelete && (
        <ConfirmDelete
          action={() => deleteRequest(p.id)}
          label="Xoá phiếu"
          confirm="Xoá hẳn phiếu này cùng dòng vật tư, lịch sử duyệt và mục đính kèm? Không khôi phục được (nhật ký thay đổi vẫn được giữ)."
          redirectTo="/phieu"
        />
      )}

      {msg && <Alert tone={msg.tone}>{msg.text}</Alert>}

      {mode && (
        <Card
          className={`flex flex-col gap-3 ${mode === "approve" ? "border-[var(--accent)]/50" : "border-[var(--danger)]/40"}`}
        >
          <h2 className="text-base font-semibold">{title}</h2>
          {mode === "approve" && p.approver?.editQty && (
            <div className="flex flex-col gap-2">
              <p className="text-xs text-[var(--muted)]">
                Số lượng duyệt (không lớn hơn số yêu cầu)
              </p>
              {p.lines.map((l) => {
                const over = l.qtyRequested != null && Number(qty[l.id]) > l.qtyRequested;
                return (
                  <label
                    key={l.id}
                    className="flex flex-wrap items-center gap-x-3 gap-y-1 rounded-lg border border-[var(--line)] px-3 py-2 text-sm"
                  >
                    <span className="min-w-0 flex-1 basis-40 font-medium">{l.name}</span>
                    <span className="num text-xs text-[var(--muted)]">
                      YC {l.qtyRequested ?? "—"} {l.unit}
                    </span>
                    <span className="flex items-center gap-2">
                      <input
                        type="number"
                        inputMode="decimal"
                        min={0}
                        max={l.qtyRequested ?? undefined}
                        step="any"
                        className={`${inputCls} num w-28 text-right ${over ? "border-[var(--danger)]" : ""}`}
                        value={qty[l.id] ?? ""}
                        onChange={(e) => setQty({ ...qty, [l.id]: e.target.value })}
                        aria-label={`Số duyệt ${l.name}`}
                        aria-invalid={over || undefined}
                      />
                      <span className="w-10 text-xs text-[var(--muted)]">{l.unit}</span>
                    </span>
                  </label>
                );
              })}
            </div>
          )}
          <Field label={needReason ? "Lý do *" : "Ý kiến (không bắt buộc)"}>
            <textarea
              className={inputCls}
              rows={3}
              value={comment}
              onChange={(e) => setComment(e.target.value)}
              required={needReason}
            />
          </Field>
          <div className="flex flex-wrap gap-2">
            <Button
              variant={mode === "approve" ? "primary" : "danger"}
              icon={mode === "approve" ? "check" : mode === "return" ? "undo" : "ban"}
              disabled={pending || (needReason && !comment.trim())}
              aria-busy={pending}
              onClick={() => {
                if (mode === "approve") {
                  const over = p.lines.find(
                    (l) => l.qtyRequested != null && Number(qty[l.id]) > l.qtyRequested,
                  );
                  if (p.approver?.editQty && over)
                    return setMsg({ tone: "error", text: vi.errors.QTY_EXCEEDS_REQUESTED });
                  run(
                    () => approveStep(p.id, comment, p.approver?.editQty ? changedQty() : null),
                    "Đã duyệt",
                  );
                } else if (mode === "return")
                  run(() => returnRequest(p.id, comment), "Đã trả lại phiếu");
                else run(() => cancelRequest(p.id, comment), "Đã huỷ phiếu");
              }}
            >
              {pending
                ? "Đang xử lý…"
                : mode === "approve"
                  ? "Xác nhận"
                  : mode === "return"
                    ? "Xác nhận trả lại"
                    : "Xác nhận huỷ"}
            </Button>
            <Button disabled={pending} onClick={() => setMode(null)}>
              Đóng
            </Button>
          </div>
        </Card>
      )}
    </div>
  );
}
