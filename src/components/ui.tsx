import Link from "next/link";
import type { ComponentProps, ReactNode } from "react";

const cx = (...c: (string | false | null | undefined)[]) => c.filter(Boolean).join(" ");

export const inputCls =
  "w-full min-w-0 rounded-lg border border-[var(--line)] bg-[var(--surface)] px-3 py-2 text-sm outline-none focus:border-[var(--accent)] focus:ring-2 focus:ring-[var(--accent)]/30";

export function Field({ label, children, className, hint }: { label: string; children: ReactNode; className?: string; hint?: string }) {
  return (
    <label className={cx("flex min-w-0 flex-col gap-1 text-xs font-semibold text-[var(--muted)]", className)}>
      {label}
      {children}
      {hint && <span className="font-normal">{hint}</span>}
    </label>
  );
}

export function Card({ children, className }: { children: ReactNode; className?: string }) {
  return <section className={cx("rounded-xl border border-[var(--line)] bg-[var(--surface)] p-4", className)}>{children}</section>;
}

type BtnProps = ComponentProps<"button"> & { variant?: "primary" | "ghost" | "danger" };
export function Button({ variant = "ghost", className, ...p }: BtnProps) {
  return (
    <button
      {...p}
      className={cx(
        "inline-flex min-h-10 items-center justify-center gap-2 rounded-lg px-4 py-2 text-sm font-semibold disabled:opacity-60",
        variant === "primary" && "bg-[var(--accent)] text-white",
        variant === "ghost" && "border border-[var(--line)] bg-[var(--surface)] hover:border-[var(--accent)]",
        variant === "danger" && "border border-red-300 bg-[var(--surface)] text-red-600",
        className,
      )}
    />
  );
}

export function LinkButton({ href, children, primary }: { href: string; children: ReactNode; primary?: boolean }) {
  return (
    <Link
      href={href}
      className={cx(
        "inline-flex min-h-10 items-center justify-center rounded-lg px-4 py-2 text-sm font-semibold",
        primary ? "bg-[var(--accent)] text-white" : "border border-[var(--line)] bg-[var(--surface)]",
      )}
    >
      {children}
    </Link>
  );
}

const statusColor: Record<string, string> = {
  draft: "bg-slate-500/15 text-slate-600 dark:text-slate-300",
  in_review: "bg-amber-500/15 text-amber-700 dark:text-amber-300",
  approved: "bg-emerald-500/15 text-emerald-700 dark:text-emerald-300",
  ordered: "bg-sky-500/15 text-sky-700 dark:text-sky-300",
  delivered: "bg-emerald-600/20 text-emerald-800 dark:text-emerald-200",
  cancelled: "bg-red-500/15 text-red-700 dark:text-red-300",
};
export function StatusBadge({ status, label }: { status: string; label: string }) {
  return <span className={cx("whitespace-nowrap rounded-full px-3 py-1 text-xs font-semibold", statusColor[status])}>{label}</span>;
}

export function Alert({ children, tone = "error" }: { children: ReactNode; tone?: "error" | "warn" | "ok" }) {
  return (
    <p
      role={tone === "error" ? "alert" : "status"}
      className={cx(
        "rounded-lg px-3 py-2 text-sm",
        tone === "error" && "bg-red-500/10 text-red-700 dark:text-red-300",
        tone === "warn" && "bg-amber-500/10 text-amber-800 dark:text-amber-300",
        tone === "ok" && "bg-emerald-500/10 text-emerald-700 dark:text-emerald-300",
      )}
    >
      {children}
    </p>
  );
}
