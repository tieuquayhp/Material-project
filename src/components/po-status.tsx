import { vi } from "@/lib/i18n/vi";
import { cx } from "@/components/ui";

const tone: Record<string, string> = {
  open: "bg-amber-500/15 text-amber-800 dark:text-amber-300",
  received: "bg-emerald-500/15 text-emerald-800 dark:text-emerald-300",
  cancelled: "bg-red-500/12 text-red-700 dark:text-red-300",
};
const dot: Record<string, string> = {
  open: "bg-amber-500",
  received: "bg-emerald-500",
  cancelled: "bg-red-500",
};

export function PoStatusBadge({ status }: { status: keyof typeof vi.poStatus }) {
  return (
    <span
      className={cx(
        "inline-flex items-center gap-1.5 whitespace-nowrap rounded-full px-2.5 py-1 text-xs font-semibold",
        tone[status],
      )}
    >
      <span className={cx("size-1.5 rounded-full", dot[status])} aria-hidden="true" />
      {vi.poStatus[status]}
    </span>
  );
}
