import Link from "next/link";
import { formatDate, formatNumber } from "@/lib/format";
import type { PoRow } from "@/lib/po-data";
import { Icon } from "@/components/icons";
import { LinkButton, cx } from "@/components/ui";
import { PoStatusBadge } from "@/components/po-status";

type Line = { id: string; line_no: number; name: string; unit: string; cap: number | null };

/** Khối đơn đặt hàng trên trang phiếu: tiến độ đặt/nhận theo dòng (FR-017) và danh sách đơn */
export function RequestOrders({
  requestId,
  lines,
  orders,
  canOrder,
}: {
  requestId: string;
  lines: Line[];
  orders: PoRow[];
  canOrder: boolean;
}) {
  if (!orders.length && !canOrder) return null;
  const ordered = new Map<string, number>();
  const received = new Map<string, number>();
  for (const o of orders)
    if (o.status !== "cancelled")
      for (const l of o.purchase_order_lines)
        if (l.request_line_id) {
          ordered.set(
            l.request_line_id,
            (ordered.get(l.request_line_id) ?? 0) + Number(l.qty_ordered),
          );
          received.set(
            l.request_line_id,
            (received.get(l.request_line_id) ?? 0) + Number(l.qty_received),
          );
        }

  return (
    <section className="overflow-hidden rounded-xl border border-[var(--line)] bg-[var(--surface)]">
      <div className="flex flex-wrap items-center justify-between gap-2 border-b border-[var(--line)] px-4 py-3">
        <h2 className="flex items-center gap-2 text-base font-semibold">
          <Icon name="send" className="text-[var(--muted)]" /> Đơn đặt hàng
        </h2>
        {canOrder && (
          <LinkButton href={`/don-dat-hang/moi?phieu=${requestId}`} icon="plus" primary>
            Đặt hàng
          </LinkButton>
        )}
      </div>
      {orders.length > 0 && (
        <ul className="num divide-y divide-[var(--line)] border-b border-[var(--line)] text-sm">
          {lines.map((l) => {
            const o = ordered.get(l.id) ?? 0;
            const r = received.get(l.id) ?? 0;
            const over = l.cap != null && o > l.cap;
            return (
              <li
                key={l.id}
                className="flex flex-wrap items-baseline justify-between gap-x-3 gap-y-0.5 px-4 py-2"
              >
                <span className="min-w-0">
                  {l.line_no}. {l.name}
                </span>
                <span className="text-xs text-[var(--muted)]">
                  Đã đặt{" "}
                  <b
                    className={cx("text-[var(--fg)]", over && "text-amber-700 dark:text-amber-300")}
                  >
                    {formatNumber(o)}/{formatNumber(l.cap)}
                  </b>{" "}
                  {l.unit} · đã nhận <b className="text-[var(--fg)]">{formatNumber(r)}</b>
                </span>
              </li>
            );
          })}
        </ul>
      )}
      {orders.length === 0 ? (
        <p className="px-4 py-3 text-sm text-[var(--muted)]">Phiếu chưa có đơn đặt hàng.</p>
      ) : (
        <ul className="divide-y divide-[var(--line)]">
          {orders.map((o) => (
            <li key={o.id}>
              <Link
                href={`/don-dat-hang/${o.id}`}
                className="flex items-center justify-between gap-3 px-4 py-3 transition-colors hover:bg-[var(--surface-2)]"
              >
                <span className="min-w-0">
                  <span className="num font-semibold">{o.po_no}</span>{" "}
                  <span className="text-sm">{o.suppliers?.name}</span>
                  <span className="num block text-xs text-[var(--muted)]">
                    Đặt {formatDate(o.order_date)} · {o.purchase_order_lines.length} dòng
                  </span>
                </span>
                <PoStatusBadge status={o.status} />
              </Link>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}
