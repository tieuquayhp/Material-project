"use client";
import { useState, type ReactNode } from "react";
import { Icon } from "@/components/icons";
import { cx } from "@/components/ui";

/** Điện thoại: ẩn các ô lọc sau nút "Bộ lọc" để danh sách hiện ngay màn hình đầu.
 *  Máy tính (≥ sm): luôn hiện như cũ. `active` = số bộ lọc đang dùng (hiện trên nút). */
export function MobileFilters({
  active,
  children,
  buttonClassName,
}: {
  active: number;
  children: ReactNode;
  buttonClassName?: string;
}) {
  const [open, setOpen] = useState(false);
  return (
    <>
      <button
        type="button"
        onClick={() => setOpen((o) => !o)}
        aria-expanded={open}
        className={cx(
          "inline-flex min-h-10 items-center justify-center gap-2 rounded-lg border border-[var(--line)] px-3 text-sm font-semibold sm:hidden",
          buttonClassName,
        )}
      >
        <Icon name="filter" className="size-4" />
        Bộ lọc
        {active > 0 && (
          <span className="num rounded-full bg-[var(--accent)] px-1.5 text-xs leading-5 text-[var(--on-accent)]">
            {active}
          </span>
        )}
        <Icon name={open ? "up" : "down"} className="size-4" />
      </button>
      <div className={cx(open ? "contents" : "hidden", "sm:contents")}>{children}</div>
    </>
  );
}
