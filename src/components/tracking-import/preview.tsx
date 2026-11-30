"use client";
import type { Counts, TrackingPreview } from "@/lib/tracking/types";
import { formatNumber } from "@/lib/format";
import { Alert, Card } from "@/components/ui";

const KIND_LABEL: Record<string, string> = {
  bao_no_TV: "Báo nợ TV",
  bao_no_VD: "Báo nợ VĐ",
  bao_no_MT: "Báo nợ MT",
  bao_no_BDH: "Báo nợ BĐH",
  lan_cap: "Lần cấp hàng",
};
const kindLabel = (k: string) =>
  KIND_LABEL[k] ??
  (k.startsWith("ncc_info:") ? `Thông tin NCC ${k.slice(9)}` : k.startsWith("danh_muc:") ? `Danh mục ${k.slice(9)}` : k);

function CountRow({ label, c }: { label: string; c: Counts }) {
  const cells: [string, number, string][] = [
    ["Thêm mới", c.new, "text-emerald-700 dark:text-emerald-300"],
    ["Thay đổi", c.changed, "text-amber-700 dark:text-amber-300"],
    ["Không đổi", c.unchanged, "text-[var(--muted)]"],
    ["Không còn trong file", c.removed, "text-red-700 dark:text-red-300"],
  ];
  return (
    <div className="flex flex-col gap-1.5">
      <p className="text-sm font-semibold">{label}</p>
      <dl className="grid grid-cols-2 gap-2 sm:grid-cols-4">
        {cells.map(([l, n, cls]) => (
          <div key={l} className="rounded-lg border border-[var(--line)] px-3 py-2">
            <dt className="text-xs text-[var(--muted)]">{l}</dt>
            <dd className={`num text-lg font-bold ${n ? cls : "text-[var(--muted)]"}`}>{formatNumber(n)}</dd>
          </div>
        ))}
      </dl>
    </div>
  );
}

/** Bản xem trước: phiên bản file đã chọn, số dòng theo loại, cảnh báo và lỗi chặn */
export function TrackingPreviewView({ preview }: { preview: TrackingPreview }) {
  const versions = Object.entries(preview.versions).sort(([a], [b]) => a.localeCompare(b));
  return (
    <Card className="flex flex-col gap-4">
      <div className="flex flex-col gap-1.5">
        <p className="text-sm font-semibold">Phiên bản file đã chọn</p>
        <ul className="grid grid-cols-1 gap-x-4 gap-y-1 text-sm sm:grid-cols-2">
          {versions.map(([k, f]) => (
            <li key={k} className="flex min-w-0 justify-between gap-2 border-b border-dashed border-[var(--line)] py-1">
              <span className="text-[var(--muted)]">{kindLabel(k)}</span>
              <span className="num min-w-0 truncate font-medium" title={f}>
                {f}
              </span>
            </li>
          ))}
        </ul>
      </div>
      <CountRow label="Dòng báo nợ (vật tư theo đợt)" c={preview.debitLines} />
      <CountRow label="Lần cấp hàng" c={preview.supplyEvents} />
      {preview.blockingErrors.map((e, i) => (
        <Alert key={i}>{e.message}. Sửa file tracking rồi tải lên lại.</Alert>
      ))}
      {preview.warnings.length > 0 && (
        <details className="rounded-lg border border-amber-500/30 bg-amber-500/5 px-3 py-2 text-sm">
          <summary className="cursor-pointer font-medium text-amber-900 dark:text-amber-300">
            {formatNumber(preview.warnings.length)} cảnh báo (không chặn việc nạp)
          </summary>
          <ul className="mt-2 flex max-h-64 flex-col gap-1 overflow-y-auto text-xs">
            {preview.warnings.map((w, i) => (
              <li key={i} className="break-words">
                <span className="text-[var(--muted)]">
                  {w.file}
                  {w.row ? ` dòng ${w.row}` : ""}:
                </span>{" "}
                {w.message}
              </li>
            ))}
          </ul>
        </details>
      )}
    </Card>
  );
}
