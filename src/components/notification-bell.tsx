"use client";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useRef, useState, useTransition } from "react";
import { Icon } from "@/components/icons";
import { cx } from "@/components/ui";
import { markRead } from "@/lib/actions/notifications";
import { kindLabel, safeLink, timeAgo, type NotificationRow } from "@/lib/notifications";

/** Chuông trên thanh trên cùng: số chưa đọc, danh sách mới nhất; bấm một thông báo thì đánh dấu đã đọc và mở bản ghi */
export function NotificationBell({ unread, items }: { unread: number; items: NotificationRow[] }) {
  const [open, setOpen] = useState(false);
  const [pending, start] = useTransition();
  const router = useRouter();
  const box = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!open) return;
    const close = (e: MouseEvent | KeyboardEvent) => {
      if (
        e instanceof KeyboardEvent ? e.key === "Escape" : !box.current?.contains(e.target as Node)
      )
        setOpen(false);
    };
    document.addEventListener("mousedown", close);
    document.addEventListener("keydown", close);
    return () => {
      document.removeEventListener("mousedown", close);
      document.removeEventListener("keydown", close);
    };
  }, [open]);

  const go = (n: NotificationRow) => {
    setOpen(false);
    start(async () => {
      if (!n.read_at) await markRead([n.id]);
      router.push(safeLink(n.link));
    });
  };

  return (
    <div ref={box} className="relative">
      <button
        type="button"
        onClick={() => setOpen((o) => !o)}
        aria-expanded={open}
        aria-haspopup="true"
        title="Thông báo"
        className="relative inline-flex size-10 items-center justify-center rounded-lg text-[var(--muted)] transition-colors hover:bg-[var(--surface-2)] hover:text-[var(--fg)]"
      >
        <Icon name="bell" className="size-5" />
        <span className="sr-only">Thông báo{unread ? `, ${unread} chưa đọc` : ""}</span>
        {unread > 0 && (
          <span className="num absolute top-0.5 right-0.5 inline-flex min-w-5 items-center justify-center rounded-full bg-red-600 px-1 text-[11px] leading-5 font-bold text-white">
            {unread > 99 ? "99+" : unread}
          </span>
        )}
      </button>
      {open && (
        <div className="fixed inset-x-3 top-14 z-40 overflow-hidden rounded-xl border border-[var(--line)] bg-[var(--surface)] shadow-lg sm:absolute sm:inset-x-auto sm:top-12 sm:right-0 sm:w-96">
          <div className="flex items-center justify-between gap-2 border-b border-[var(--line)] px-4 py-2.5">
            <span className="text-sm font-semibold">Thông báo</span>
            {unread > 0 && (
              <button
                type="button"
                disabled={pending}
                onClick={() => start(async () => void (await markRead()))}
                className="min-h-8 rounded-md px-2 text-xs font-semibold text-[var(--accent)] hover:bg-[var(--accent-soft)]"
              >
                Đánh dấu đã đọc tất cả
              </button>
            )}
          </div>
          {items.length === 0 ? (
            <p className="px-4 py-6 text-center text-sm text-[var(--muted)]">Chưa có thông báo</p>
          ) : (
            <ul className="max-h-[60vh] divide-y divide-[var(--line)] overflow-y-auto">
              {items.map((n) => (
                <li key={n.id}>
                  <button
                    type="button"
                    onClick={() => go(n)}
                    className={cx(
                      "flex w-full gap-3 px-4 py-3 text-left transition-colors hover:bg-[var(--surface-2)]",
                      !n.read_at && "bg-[var(--accent-soft)]/40",
                    )}
                  >
                    <span
                      className={cx(
                        "mt-1.5 size-2 shrink-0 rounded-full",
                        n.read_at ? "bg-transparent" : "bg-[var(--accent)]",
                      )}
                      aria-hidden="true"
                    />
                    <span className="min-w-0 flex-1">
                      <span className="block text-sm font-semibold">
                        {n.title || kindLabel(n.kind)}
                      </span>
                      {n.body && (
                        <span className="mt-0.5 block text-xs text-[var(--muted)]">{n.body}</span>
                      )}
                      <span className="mt-1 block text-[11px] text-[var(--muted)]">
                        {kindLabel(n.kind)} · {timeAgo(n.created_at)}
                      </span>
                    </span>
                  </button>
                </li>
              ))}
            </ul>
          )}
          <Link
            href="/thong-bao"
            onClick={() => setOpen(false)}
            className="block border-t border-[var(--line)] px-4 py-2.5 text-center text-sm font-semibold text-[var(--accent)] hover:bg-[var(--surface-2)]"
          >
            Xem tất cả và cài đặt
          </Link>
        </div>
      )}
    </div>
  );
}
