"use client";
import { useOptimistic, useState, useTransition } from "react";
import { Alert, Button, cx } from "@/components/ui";
import { markRead, setNotificationPref } from "@/lib/actions/notifications";

/** Nút đánh dấu đã đọc tất cả trên trang Thông báo */
export function MarkAllRead({ disabled }: { disabled?: boolean }) {
  const [pending, start] = useTransition();
  return (
    <Button
      icon="check"
      disabled={disabled || pending}
      onClick={() => start(async () => void (await markRead()))}
    >
      Đánh dấu đã đọc tất cả
    </Button>
  );
}

/** Bật/tắt từng loại thông báo của chính mình */
export function NotificationSettings({
  kinds,
}: {
  kinds: { kind: string; label: string; hint: string; enabled: boolean }[];
}) {
  const [state, setState] = useOptimistic(
    Object.fromEntries(kinds.map((k) => [k.kind, k.enabled])) as Record<string, boolean>,
    (s, p: { kind: string; on: boolean }) => ({ ...s, [p.kind]: p.on }),
  );
  const [error, setError] = useState<string | null>(null);
  const [, start] = useTransition();

  const toggle = (kind: string) =>
    start(async () => {
      const on = !state[kind];
      setState({ kind, on });
      const r = await setNotificationPref(kind, on);
      setError(r.ok ? null : r.message);
    });

  return (
    <div className="flex flex-col gap-2">
      {error && <Alert>{error}</Alert>}
      <ul className="divide-y divide-[var(--line)]">
        {kinds.map((k) => {
          const on = state[k.kind];
          return (
            <li key={k.kind} className="flex items-center justify-between gap-4 py-3">
              <span className="min-w-0">
                <span className="block text-sm font-semibold">{k.label}</span>
                <span className="block text-xs text-[var(--muted)]">{k.hint}</span>
              </span>
              <button
                type="button"
                role="switch"
                aria-checked={on}
                aria-label={k.label}
                onClick={() => toggle(k.kind)}
                className={cx(
                  "relative inline-flex h-7 w-12 shrink-0 items-center rounded-full transition-colors",
                  on ? "bg-[var(--accent)]" : "bg-[var(--line)]",
                )}
              >
                <span
                  className={cx(
                    "inline-block size-5 rounded-full bg-white shadow transition-transform",
                    on ? "translate-x-6" : "translate-x-1",
                  )}
                />
              </button>
            </li>
          );
        })}
      </ul>
    </div>
  );
}
