import Link from "next/link";
import type { ComponentProps, ReactNode } from "react";
import { Icon, type IconName } from "@/components/icons";

export const cx = (...c: (string | false | null | undefined)[]) => c.filter(Boolean).join(" ");

// text-base trên điện thoại để iOS không tự phóng to khi chạm vào ô nhập
export const inputCls =
  "w-full min-w-0 min-h-10 rounded-lg border border-[var(--line)] bg-[var(--surface)] px-3 py-2 text-base text-[var(--fg)] placeholder:text-[var(--muted)] transition-colors outline-none hover:border-[var(--muted)] focus:border-[var(--ring)] focus:ring-2 focus:ring-[var(--ring)]/25 focus-visible:outline-none disabled:bg-[var(--surface-2)] disabled:text-[var(--muted)] disabled:hover:border-[var(--line)] sm:text-sm";

export function Field({
  label,
  children,
  className,
  hint,
}: {
  label: string;
  children: ReactNode;
  className?: string;
  hint?: string;
}) {
  return (
    <label
      className={cx(
        "flex min-w-0 flex-col gap-1.5 text-[13px] font-medium text-[var(--muted)]",
        className,
      )}
    >
      {label}
      {children}
      {hint && <span className="text-xs font-normal">{hint}</span>}
    </label>
  );
}

/** flush: bỏ lề trong để bảng/tiêu đề tràn sát viền thẻ */
export function Card({ children, className, flush }: { children: ReactNode; className?: string; flush?: boolean }) {
  return (
    <section
      className={cx(
        "overflow-hidden rounded-xl border border-[var(--line)] bg-[var(--surface)] shadow-[0_1px_2px_rgb(15_23_42/0.04)]",
        !flush && "p-4",
        className,
      )}
    >
      {children}
    </section>
  );
}

export function PageHeader({
  title,
  back,
  children,
}: {
  title: ReactNode;
  back?: { href: string; label: string };
  children?: ReactNode;
}) {
  return (
    <div className="flex flex-wrap items-end justify-between gap-3">
      <div className="min-w-0">
        {back && (
          <Link
            href={back.href}
            className="-ml-1 mb-1 inline-flex min-h-8 items-center gap-1 rounded-md px-1 text-sm text-[var(--muted)] hover:text-[var(--fg)]"
          >
            <Icon name="left" /> {back.label}
          </Link>
        )}
        <h1 className="text-xl font-bold tracking-tight text-balance sm:text-2xl">{title}</h1>
      </div>
      {children && <div className="flex flex-wrap items-center gap-2">{children}</div>}
    </div>
  );
}

export function SectionTitle({ children, aside }: { children: ReactNode; aside?: ReactNode }) {
  return (
    <div className="mb-3 flex items-center justify-between gap-2">
      <h2 className="min-w-0 text-base font-semibold">{children}</h2>
      {aside && <span className="shrink-0 text-xs whitespace-nowrap text-[var(--muted)]">{aside}</span>}
    </div>
  );
}

type Variant = "primary" | "ghost" | "danger";
const btnBase =
  "inline-flex min-h-10 items-center justify-center gap-2 rounded-lg px-4 py-2 text-sm font-semibold whitespace-nowrap transition-colors duration-150 disabled:pointer-events-none disabled:opacity-50";
const btnVariant: Record<Variant, string> = {
  primary: "bg-[var(--accent)] text-[var(--on-accent)] hover:bg-[var(--accent-hover)]",
  ghost:
    "border border-[var(--line)] bg-[var(--surface)] text-[var(--fg)] hover:border-[var(--muted)] hover:bg-[var(--surface-2)]",
  danger:
    "border border-[var(--danger)]/40 bg-[var(--surface)] text-[var(--danger)] hover:bg-[var(--danger)]/10",
};
export const buttonCls = (variant: Variant = "ghost", className?: string) =>
  cx(btnBase, btnVariant[variant], className);

type BtnProps = ComponentProps<"button"> & { variant?: Variant; icon?: IconName };
export function Button({ variant = "ghost", className, icon, children, ...p }: BtnProps) {
  return (
    <button {...p} className={buttonCls(variant, className)}>
      {icon && <Icon name={icon} />}
      {children}
    </button>
  );
}

export function LinkButton({
  href,
  children,
  primary,
  icon,
}: {
  href: string;
  children: ReactNode;
  primary?: boolean;
  icon?: IconName;
}) {
  return (
    <Link href={href} className={buttonCls(primary ? "primary" : "ghost")}>
      {icon && <Icon name={icon} />}
      {children}
    </Link>
  );
}

const statusColor: Record<string, string> = {
  draft: "bg-slate-500/12 text-slate-700 dark:text-slate-300",
  in_review: "bg-amber-500/15 text-amber-800 dark:text-amber-300",
  returned: "bg-orange-500/15 text-orange-800 dark:text-orange-300",
  approved: "bg-emerald-500/15 text-emerald-800 dark:text-emerald-300",
  ordered: "bg-sky-500/15 text-sky-800 dark:text-sky-300",
  delivered: "bg-teal-600/15 text-teal-800 dark:text-teal-300",
  cancelled: "bg-red-500/12 text-red-700 dark:text-red-300",
  // trạng thái hợp đồng NCC
  active: "bg-emerald-500/15 text-emerald-800 dark:text-emerald-300",
  expiring: "bg-amber-500/15 text-amber-800 dark:text-amber-300",
  expired: "bg-slate-500/12 text-slate-700 dark:text-slate-300",
  not_started: "bg-sky-500/15 text-sky-800 dark:text-sky-300",
  // cờ dashboard khối lượng
  over: "bg-red-500/12 text-red-700 dark:text-red-300",
  outside_contract: "bg-amber-500/15 text-amber-800 dark:text-amber-300",
  unlimited: "bg-sky-500/15 text-sky-800 dark:text-sky-300",
  ok: "bg-emerald-500/15 text-emerald-800 dark:text-emerald-300",
};
export const statusDot: Record<string, string> = {
  draft: "bg-slate-400",
  in_review: "bg-amber-500",
  returned: "bg-orange-500",
  approved: "bg-emerald-500",
  ordered: "bg-sky-500",
  delivered: "bg-teal-600",
  cancelled: "bg-red-500",
  active: "bg-emerald-500",
  expiring: "bg-amber-500",
  expired: "bg-slate-400",
  not_started: "bg-sky-500",
  over: "bg-red-500",
  outside_contract: "bg-amber-500",
  unlimited: "bg-sky-500",
  ok: "bg-emerald-500",
};
export function StatusBadge({ status, label }: { status: string; label: string }) {
  return (
    <span
      className={cx(
        "inline-flex items-center gap-1.5 whitespace-nowrap rounded-full px-2.5 py-1 text-xs font-semibold",
        statusColor[status],
      )}
    >
      <span className={cx("size-1.5 rounded-full", statusDot[status])} aria-hidden="true" />
      {label}
    </span>
  );
}

export function Alert({
  children,
  tone = "error",
}: {
  children: ReactNode;
  tone?: "error" | "warn" | "ok";
}) {
  return (
    <p
      role={tone === "error" ? "alert" : "status"}
      className={cx(
        "rounded-lg border px-3 py-2 text-sm",
        tone === "error" && "border-red-500/30 bg-red-500/10 text-red-800 dark:text-red-300",
        tone === "warn" && "border-amber-500/30 bg-amber-500/10 text-amber-900 dark:text-amber-300",
        tone === "ok" &&
          "border-emerald-500/30 bg-emerald-500/10 text-emerald-800 dark:text-emerald-300",
      )}
    >
      {children}
    </p>
  );
}

export function EmptyState({ children, action }: { children: ReactNode; action?: ReactNode }) {
  return (
    <div className="flex flex-col items-center gap-3 rounded-xl border border-dashed border-[var(--line)] bg-[var(--surface)] px-6 py-10 text-center text-sm text-[var(--muted)]">
      <Icon name="inbox" className="size-8 opacity-60" />
      <p>{children}</p>
      {action}
    </div>
  );
}

/** Danh sách dạng thẻ liền khối, mỗi dòng là một liên kết */
export function RowList({ children }: { children: ReactNode }) {
  return (
    <ul className="divide-y divide-[var(--line)] overflow-hidden rounded-xl border border-[var(--line)] bg-[var(--surface)]">
      {children}
    </ul>
  );
}
export const rowLinkCls =
  "flex items-center justify-between gap-3 px-4 py-3 transition-colors duration-150 hover:bg-[var(--surface-2)] focus-visible:-outline-offset-2";
