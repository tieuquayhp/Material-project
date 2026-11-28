"use client";
import { useActionState, useEffect, useRef, type ReactNode } from "react";
import type { FormState } from "@/lib/actions/admin";
import { Alert, Button } from "@/components/ui";

/** Form quản trị dùng Server Action, hiện kết quả ngay dưới form. */
export function AdminForm({
  action,
  children,
  submitLabel = "Lưu",
  resetOnOk,
  className,
}: {
  action: (s: FormState, fd: FormData) => Promise<FormState>;
  children: ReactNode;
  submitLabel?: string;
  resetOnOk?: boolean;
  className?: string;
}) {
  const [state, run, pending] = useActionState(action, null);
  const ref = useRef<HTMLFormElement>(null);
  useEffect(() => {
    if (state?.ok && resetOnOk) ref.current?.reset();
  }, [state, resetOnOk]);
  return (
    <form ref={ref} action={run} className={className ?? "flex flex-col gap-2"}>
      {children}
      <div className="flex flex-wrap items-center gap-2">
        <Button variant="primary" disabled={pending}>
          {pending ? "Đang lưu…" : submitLabel}
        </Button>
        {state && (state.ok ? <Alert tone="ok">Đã lưu</Alert> : <Alert>{state.message}</Alert>)}
      </div>
    </form>
  );
}

export function Check({
  name,
  label,
  defaultChecked,
  value,
}: {
  name: string;
  label: string;
  defaultChecked?: boolean;
  value?: string;
}) {
  return (
    <label className="inline-flex min-h-10 items-center gap-2 text-sm">
      <input
        type="checkbox"
        name={name}
        value={value}
        defaultChecked={defaultChecked}
        className="size-4 accent-[var(--accent)]"
      />
      {label}
    </label>
  );
}
