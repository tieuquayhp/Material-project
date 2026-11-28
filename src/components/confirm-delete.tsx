"use client";
import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import type { ActionResult } from "@/lib/actions/result";
import { Alert, Button } from "@/components/ui";

/** Nút xoá có bước xác nhận ngay trên trang (không dùng hộp thoại trình duyệt) */
export function ConfirmDelete({
  action,
  label = "Xoá",
  confirm,
  redirectTo,
  compact,
}: {
  action: () => Promise<ActionResult<null>>;
  label?: string;
  confirm: string;
  redirectTo?: string;
  compact?: boolean;
}) {
  const router = useRouter();
  const [ask, setAsk] = useState(false);
  const [err, setErr] = useState("");
  const [pending, start] = useTransition();
  const run = () =>
    start(async () => {
      const res = await action();
      if (!res.ok) return setErr(res.message);
      setAsk(false);
      if (redirectTo) router.push(redirectTo);
      router.refresh();
    });
  if (!ask)
    return (
      <Button
        type="button"
        variant={compact ? "ghost" : "danger"}
        icon="trash"
        className={compact ? "px-2.5" : undefined}
        aria-label={compact ? label : undefined}
        onClick={() => {
          setErr("");
          setAsk(true);
        }}
      >
        {compact ? null : label}
      </Button>
    );
  return (
    <div className="flex flex-col gap-2">
      <Alert tone="warn">
        <span className="block">{confirm}</span>
        <span className="mt-2 flex flex-wrap gap-2">
          <Button type="button" variant="danger" icon="trash" disabled={pending} onClick={run}>
            {pending ? "Đang xoá…" : "Xác nhận xoá"}
          </Button>
          <Button type="button" onClick={() => setAsk(false)}>
            Không xoá
          </Button>
        </span>
      </Alert>
      {err && <Alert>{err}</Alert>}
    </div>
  );
}
