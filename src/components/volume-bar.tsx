import { cx } from "@/components/ui";
import { toneOf, usedPct, type LimitLine, type Tone } from "@/lib/volume-limit";
import { formatNumber } from "@/lib/format";

const f1 = (n: number) => formatNumber(Math.round(n * 10) / 10);

/** Thanh khối lượng: đậm = đã cấp, nhạt = kỳ này, đỏ = phần vượt; vạch đen = mức được duyệt khi có vượt */
export function VolumeBar({ line, className }: { line: LimitLine; className?: string }) {
  const { had, now, lim, unit } = line;
  const max = Math.max(lim, had + now) || 1;
  const w = (x: number) => `${(x / max) * 100}%`;
  const inside = Math.max(0, Math.min(now, lim - had));
  const over = Math.max(0, had + now - lim);
  return (
    <div
      role="img"
      aria-label={`Đã cấp ${f1(had)}, kỳ này ${f1(now)}, được duyệt ${f1(lim)} ${unit}`}
      className={cx("relative flex h-3.5 overflow-hidden rounded bg-[var(--surface-2)]", className)}
    >
      <i className="block h-full bg-[var(--accent)]" style={{ width: w(Math.min(had, lim)) }} />
      <i className="block h-full bg-[#79a5ff] dark:bg-[#c0d4ff]" style={{ width: w(inside) }} />
      <i className="block h-full bg-[var(--danger)]" style={{ width: w(over) }} />
      {over > 0 && <span className="absolute inset-y-0 w-[3px] bg-[var(--fg)]" style={{ left: w(lim) }} />}
    </div>
  );
}

/** Dòng phần trăm + thanh cho một vật tư */
export function LimitMeter({ line }: { line: LimitLine }) {
  const p = usedPct(line);
  const tone = toneOf(p);
  return (
    <div className="flex flex-col gap-1.5">
      <p className="flex flex-wrap items-baseline gap-x-2 text-sm">
        <span className={cx("num text-lg font-bold", tone === "o" && "text-[var(--danger)]", tone === "w" && "text-amber-700 dark:text-amber-300")}>{f1(p)}%</span>
        <span className="text-xs text-[var(--muted)]">
          {p > 100 ? "khối lượng được duyệt, đã vượt" : "khối lượng được duyệt sau kỳ này"} · {f1(line.had + line.now)}/{f1(line.lim)} {line.unit}
        </span>
      </p>
      <VolumeBar line={line} />
    </div>
  );
}

const verdictCls: Record<Tone, string> = {
  "": "bg-[var(--surface-2)]",
  w: "bg-amber-500/15 text-amber-900 dark:text-amber-200",
  o: "bg-red-500/10 text-[var(--danger)]",
};

/** Ô kết luận đầu phiếu: vượt (đỏ), sắp hết (vàng) hoặc trong mức */
export function Verdict({ tone, headline, hint }: { tone: Tone; headline: string; hint: string }) {
  return (
    <div className={cx("flex flex-col gap-0.5 rounded-xl px-4 py-3.5", verdictCls[tone])} role={tone === "o" ? "alert" : "status"}>
      <b className="text-base leading-snug">{headline}</b>
      <span className={cx("text-sm", tone === "" && "text-[var(--muted)]")}>{hint}</span>
    </div>
  );
}
