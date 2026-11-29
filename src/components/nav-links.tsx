"use client";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { useEffect, useRef } from "react";
import { Icon, type IconName } from "@/components/icons";
import { cx } from "@/components/ui";

export type NavItem = {
  href: string;
  label: string;
  short?: string;
  icon?: IconName;
  badge?: number;
  /** các đường dẫn khác cũng làm mục này sáng lên */
  match?: string[];
};

const isActive = (path: string, href: string) => path === href || path.startsWith(`${href}/`);
const isOn = (path: string, n: NavItem) =>
  [n.href, ...(n.match ?? [])].some((h) => isActive(path, h));

/** Thanh điều hướng chính: ngang trên máy tính, cố định dưới cùng trên điện thoại */
export function MainNav({ items, variant }: { items: NavItem[]; variant: "top" | "bottom" }) {
  const path = usePathname();
  if (variant === "top")
    return (
      <nav aria-label="Điều hướng chính" className="hidden gap-1 sm:flex">
        {items.map((n) => {
          const on = isOn(path, n);
          return (
            <Link
              key={n.href}
              href={n.href}
              aria-current={on ? "page" : undefined}
              className={cx(
                "inline-flex min-h-10 items-center gap-2 rounded-lg px-3 text-sm font-semibold transition-colors duration-150",
                on
                  ? "bg-[var(--accent-soft)] text-[var(--accent)]"
                  : "text-[var(--muted)] hover:bg-[var(--surface-2)] hover:text-[var(--fg)]",
              )}
            >
              {n.icon && <Icon name={n.icon} />}
              {n.label}
              {!!n.badge && <Count n={n.badge} />}
            </Link>
          );
        })}
      </nav>
    );
  return (
    <nav
      aria-label="Điều hướng chính"
      className="fixed inset-x-0 bottom-0 z-30 grid border-t border-[var(--line)] bg-[var(--surface)]/95 pb-[env(safe-area-inset-bottom)] backdrop-blur sm:hidden"
      style={{ gridTemplateColumns: `repeat(${items.length}, minmax(0, 1fr))` }}
    >
      {items.map((n) => {
        const on = isOn(path, n);
        return (
          <Link
            key={n.href}
            href={n.href}
            aria-current={on ? "page" : undefined}
            className={cx(
              "relative flex h-16 flex-col items-center justify-center gap-1 text-[11px] font-semibold",
              on ? "text-[var(--accent)]" : "text-[var(--muted)]",
            )}
          >
            <span
              className={cx(
                "relative flex h-7 w-12 items-center justify-center rounded-full transition-colors",
                on && "bg-[var(--accent-soft)]",
              )}
            >
              {n.icon && <Icon name={n.icon} className="size-5" />}
              {!!n.badge && (
                <span className="absolute -top-1 right-0">
                  <Count n={n.badge} />
                </span>
              )}
            </span>
            {n.short ?? n.label}
          </Link>
        );
      })}
    </nav>
  );
}

function Count({ n }: { n: number }) {
  return (
    <span className="num inline-flex min-w-5 items-center justify-center rounded-full bg-red-600 px-1.5 text-[11px] leading-5 font-bold text-white">
      {n > 99 ? "99+" : n}
      <span className="sr-only"> phiếu</span>
    </span>
  );
}

/** Thanh tab phụ (quản trị, quản lý vật tư) */
export function SubTabs({ items, label = "Mục quản trị" }: { items: NavItem[]; label?: string }) {
  const path = usePathname();
  const ref = useRef<HTMLElement>(null);
  // điện thoại: tab đang mở có thể nằm ngoài màn hình → cuộn thanh tab cho nó hiện ra
  useEffect(() => {
    const nav = ref.current;
    const a = nav?.querySelector<HTMLElement>('[aria-current="page"]');
    if (!nav || !a) return;
    nav.scrollLeft = Math.max(0, a.offsetLeft - (nav.clientWidth - a.offsetWidth) / 2);
  }, [path]);
  return (
    <nav ref={ref} aria-label={label} className="-mx-4 overflow-x-auto px-4 [scrollbar-width:none]">
      <div className="flex w-max gap-1 rounded-xl border border-[var(--line)] bg-[var(--surface)] p-1">
        {items.map((t) => {
          const on = isOn(path, t);
          return (
            <Link
              key={t.href}
              href={t.href}
              aria-current={on ? "page" : undefined}
              className={cx(
                "inline-flex min-h-9 items-center rounded-lg px-3 text-sm font-semibold whitespace-nowrap transition-colors duration-150",
                on
                  ? "bg-[var(--accent)] text-[var(--on-accent)]"
                  : "text-[var(--muted)] hover:bg-[var(--surface-2)] hover:text-[var(--fg)]",
              )}
            >
              {t.label}
              {!!t.badge && (
                <span className="num ml-1.5">
                  <Count n={t.badge} />
                </span>
              )}
            </Link>
          );
        })}
      </div>
    </nav>
  );
}
