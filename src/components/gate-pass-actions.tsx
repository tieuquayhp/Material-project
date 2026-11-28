"use client";
import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { cancelGatePass, decideGatePass, submitGatePass } from "@/lib/actions/gate-passes";
import type { ActionResult } from "@/lib/actions/result";
import { Icon } from "@/components/icons";
import { Alert, Button, Card, Field, LinkButton, buttonCls, inputCls } from "@/components/ui";

export function GatePassActions(p: {
  id: string;
  canEdit: boolean;
  canSubmit: boolean;
  canDecide: boolean;
  canCancel: boolean;
  canCopy: boolean;
}) {
  const router = useRouter();
  const [pending, start] = useTransition();
  const [msg, setMsg] = useState<{ tone: "error" | "ok"; text: string } | null>(null);
  const [mode, setMode] = useState<"approve" | "reject" | "cancel" | null>(null);
  const [note, setNote] = useState("");

  const run = (fn: () => Promise<ActionResult<unknown>>, okText: string) =>
    start(async () => {
      const res = await fn();
      if (res.ok) {
        setMsg({ tone: "ok", text: okText });
        setMode(null);
        setNote("");
        router.refresh();
      } else setMsg({ tone: "error", text: res.message });
    });

  const toggle = (m: typeof mode) => setMode(mode === m ? null : m);

  return (
    <div className="flex flex-col gap-3">
      <div className="flex flex-wrap gap-2">
        {p.canDecide && (
          <>
            <Button variant="primary" icon="check" disabled={pending} aria-expanded={mode === "approve"} onClick={() => toggle("approve")}>
              Duyệt
            </Button>
            <Button icon="undo" disabled={pending} aria-expanded={mode === "reject"} onClick={() => toggle("reject")}>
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
            onClick={() => run(() => submitGatePass(p.id), "Đã gửi duyệt")}
          >
            {pending ? "Đang gửi…" : "Gửi duyệt"}
          </Button>
        )}
        {p.canEdit && (
          <LinkButton href={`/thu-tuc/giay-vao-cong/${p.id}/sua`} icon="pencil">
            Sửa
          </LinkButton>
        )}
        <a href={`/api/giay-vao-cong/${p.id}/pdf`} target="_blank" rel="noopener" className={buttonCls("ghost")}>
          <Icon name="printer" /> In / Xuất PDF
        </a>
        {p.canCopy && (
          <LinkButton href={`/thu-tuc/giay-vao-cong/moi?tu=${p.id}`} icon="copy">
            Lập lại từ giấy này
          </LinkButton>
        )}
        {p.canCancel && (
          <Button variant="danger" icon="ban" className="sm:ml-auto" disabled={pending} aria-expanded={mode === "cancel"} onClick={() => toggle("cancel")}>
            Huỷ giấy
          </Button>
        )}
      </div>

      {msg && <Alert tone={msg.tone}>{msg.text}</Alert>}

      {mode && (
        <Card className={`flex flex-col gap-3 ${mode === "approve" ? "border-[var(--accent)]/50" : "border-[var(--danger)]/40"}`}>
          <h2 className="text-base font-semibold">
            {mode === "approve" ? "Duyệt giấy vào cổng" : mode === "reject" ? "Trả lại giấy" : "Huỷ giấy"}
          </h2>
          {mode !== "cancel" && (
            <Field label={mode === "reject" ? "Lý do trả lại *" : "Ý kiến (không bắt buộc)"}>
              <textarea className={inputCls} rows={3} value={note} onChange={(e) => setNote(e.target.value)} />
            </Field>
          )}
          {mode === "cancel" && <p className="text-sm">Giấy đã huỷ không dùng lại được. Bạn chắc chắn muốn huỷ?</p>}
          <div className="flex flex-wrap gap-2">
            <Button
              variant={mode === "approve" ? "primary" : "danger"}
              icon={mode === "approve" ? "check" : mode === "reject" ? "undo" : "ban"}
              disabled={pending || (mode === "reject" && !note.trim())}
              aria-busy={pending}
              onClick={() =>
                mode === "cancel"
                  ? run(() => cancelGatePass(p.id), "Đã huỷ giấy")
                  : run(() => decideGatePass(p.id, mode === "approve", note), mode === "approve" ? "Đã duyệt" : "Đã trả lại")
              }
            >
              {mode === "approve" ? "Xác nhận duyệt" : mode === "reject" ? "Trả lại" : "Huỷ giấy"}
            </Button>
            <Button onClick={() => setMode(null)} disabled={pending}>
              Thôi
            </Button>
          </div>
        </Card>
      )}
    </div>
  );
}
