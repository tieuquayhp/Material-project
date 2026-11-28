"use client";
import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { cancelGatePass, recordGatePassResult, submitGatePass } from "@/lib/actions/gate-passes";
import type { ActionResult } from "@/lib/actions/result";
import { Icon } from "@/components/icons";
import { Alert, Button, Card, Field, LinkButton, buttonCls, inputCls } from "@/components/ui";

export function GatePassActions(p: {
  id: string;
  hasCrane: boolean;
  canEdit: boolean;
  canSubmit: boolean;
  canRecord: boolean;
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
  const doc = (key: string, label: string) => (
    <a href={`/api/giay-vao-cong/${p.id}/${key}`} className={buttonCls("ghost")}>
      <Icon name="download" /> {label}
    </a>
  );

  return (
    <div className="flex flex-col gap-3">
      <div className="flex flex-wrap gap-2">
        {doc("giay-phep", "Giấy phép VTTB (.docx)")}
        {p.hasCrane && doc("visitor-request", "Visitor request")}
        {p.hasCrane && doc("safety-induction", "Safety induction")}
      </div>
      <div className="flex flex-wrap gap-2">
        {p.canSubmit && (
          <Button
            variant="primary"
            icon="send"
            disabled={pending}
            aria-busy={pending}
            onClick={() => run(() => submitGatePass(p.id), "Đã đánh dấu nộp CĐT")}
          >
            Đã nộp CĐT
          </Button>
        )}
        {p.canRecord && (
          <>
            <Button variant="primary" icon="check" disabled={pending} aria-expanded={mode === "approve"} onClick={() => toggle("approve")}>
              CĐT đồng ý
            </Button>
            <Button icon="x" disabled={pending} aria-expanded={mode === "reject"} onClick={() => toggle("reject")}>
              CĐT không đồng ý
            </Button>
          </>
        )}
        {p.canEdit && (
          <LinkButton href={`/thu-tuc/giay-vao-cong/${p.id}/sua`} icon="pencil">
            Sửa
          </LinkButton>
        )}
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
            {mode === "approve" ? "Ghi nhận CĐT đồng ý" : mode === "reject" ? "Ghi nhận CĐT không đồng ý" : "Huỷ giấy"}
          </h2>
          {mode !== "cancel" ? (
            <Field label={mode === "reject" ? "Lý do CĐT không đồng ý *" : "Ghi chú (không bắt buộc)"}>
              <textarea className={inputCls} rows={3} value={note} onChange={(e) => setNote(e.target.value)} />
            </Field>
          ) : (
            <p className="text-sm">Giấy đã huỷ không dùng lại được. Bạn chắc chắn muốn huỷ?</p>
          )}
          <div className="flex flex-wrap gap-2">
            <Button
              variant={mode === "approve" ? "primary" : "danger"}
              icon={mode === "approve" ? "check" : mode === "reject" ? "x" : "ban"}
              disabled={pending || (mode === "reject" && !note.trim())}
              aria-busy={pending}
              onClick={() =>
                mode === "cancel"
                  ? run(() => cancelGatePass(p.id), "Đã huỷ giấy")
                  : run(() => recordGatePassResult(p.id, mode === "approve", note), "Đã ghi kết quả CĐT")
              }
            >
              Xác nhận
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
