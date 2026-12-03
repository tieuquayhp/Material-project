import Link from "next/link";
import { notFound } from "next/navigation";
import { can, canWriteFor, getMe } from "@/lib/data";
import { NoAccess } from "@/components/no-access";
import { supabaseServer } from "@/lib/supabase/server";
import { formatDate, formatNumber } from "@/lib/format";
import { vi } from "@/lib/i18n/vi";
import { PO_SELECT, type PoRow } from "@/lib/po-data";
import { printDefaults } from "@/lib/po-print";
import { Card, PageHeader, SectionTitle, cx } from "@/components/ui";
import { PoActions } from "@/components/po-actions";
import { PoStatusBadge } from "@/components/po-status";

export const metadata = { title: "Đơn đặt hàng" };

export default async function PoDetailPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const sb = await supabaseServer();
  const [me, { data }] = await Promise.all([
    getMe(),
    sb.from("purchase_orders").select(PO_SELECT).eq("id", id).single(),
  ]);
  if (!data) notFound();
  const o = data as unknown as PoRow;
  // hợp đồng gắn với đơn (bỏ qua nếu CSDL chưa có cột contract_id hoặc không xem được hợp đồng)
  const cRes = can(me, "contracts.view")
    ? await sb.from("purchase_orders").select("supplier_contracts(id, contract_no)").eq("id", id).maybeSingle()
    : null;
  const contract = (cRes?.data as unknown as { supplier_contracts: { id: string; contract_no: string } | null } | null)
    ?.supplier_contracts;
  const lines = [...o.purchase_order_lines].sort((a, b) => a.line_no - b.line_no);
  const canWrite =
    canWriteFor(me, "po", o.company_id);
  const tot = lines.reduce((a, l) => a + Number(l.qty_ordered), 0);
  const got = lines.reduce(
    (a, l) => a + Math.min(Number(l.qty_received), Number(l.qty_ordered)),
    0,
  );
  const pct = tot ? Math.round((got / tot) * 100) : 0;
  const hasPrice = lines.some((l) => l.unit_price != null);
  const amount = lines.reduce((a, l) => a + Number(l.qty_ordered) * Number(l.unit_price ?? 0), 0);

  const info: [string, React.ReactNode][] = [
    ["Nhà cung cấp", o.suppliers?.name],
    ["Công ty", o.companies?.name],
    [
      "Phiếu đề nghị",
      o.requests ? (
        <Link
          href={`/phieu/${o.requests.id}`}
          className="num text-[var(--link)] underline-offset-2 hover:underline"
        >
          {o.requests.request_no ?? "chưa có số"}
        </Link>
      ) : null,
    ],
    [
      "Hợp đồng",
      contract ? (
        <Link href={`/hop-dong/${contract.id}`} className="num text-[var(--link)] underline-offset-2 hover:underline">
          {contract.contract_no}
        </Link>
      ) : null,
    ],
    ["Ngày đặt", formatDate(o.order_date)],
    ["Ngày giao dự kiến", formatDate(o.expected_date)],
    ["Ghi chú", o.note],
  ];

  if (!can(me, "po.view")) return <NoAccess what="đơn đặt hàng" />;
  return (
    <section className="flex flex-col gap-4">
      <PageHeader
        title={<span className="num">Đơn {o.po_no}</span>}
        back={{ href: "/don-dat-hang", label: "Đơn đặt hàng" }}
      >
        <PoStatusBadge status={o.status} />
      </PageHeader>

      <PoActions
        id={o.id}
        poNo={o.po_no}
        canWrite={!!canWrite}
        cancelled={o.status === "cancelled"}
        hasReceipts={lines.some((l) => Number(l.qty_received) > 0)}
        print={await printDefaults(o)}
        lines={lines.map((l) => ({
          id: l.id,
          lineNo: l.line_no,
          name: l.name,
          unit: l.unit,
          qtyOrdered: Number(l.qty_ordered),
          qtyReceived: Number(l.qty_received),
        }))}
      />

      <div className="grid grid-cols-1 gap-4 lg:grid-cols-3">
        <Card className="lg:col-span-1">
          <SectionTitle>Thông tin đơn</SectionTitle>
          <dl className="grid grid-cols-1 gap-y-3 text-sm">
            {info
              .filter(([, v]) => v)
              .map(([k, v]) => (
                <div key={k}>
                  <dt className="text-xs text-[var(--muted)]">{k}</dt>
                  <dd className="mt-0.5 font-medium break-words">{v}</dd>
                </div>
              ))}
          </dl>
        </Card>
        <Card flush className="lg:col-span-2">
          <div className="flex items-center justify-between gap-3 border-b border-[var(--line)] px-4 py-3">
            <h2 className="text-base font-semibold">Vật tư đặt</h2>
            <span className="num text-xs text-[var(--muted)]">Đã nhận {pct}%</span>
          </div>
          <div className="h-1 bg-[var(--surface-2)]" aria-hidden="true">
            <div className="h-1 bg-emerald-500" style={{ width: `${pct}%` }} />
          </div>
          <div className="overflow-x-auto">
            <table className="num w-full text-sm">
              <thead className="bg-[var(--surface-2)] text-xs text-[var(--muted)]">
                <tr>
                  <th scope="col" className="w-10 px-4 py-2 text-left font-semibold">
                    TT
                  </th>
                  <th scope="col" className="px-2 py-2 text-left font-semibold">
                    Tên vật tư
                  </th>
                  <th scope="col" className="px-2 py-2 text-left font-semibold">
                    ĐVT
                  </th>
                  <th scope="col" className="px-2 py-2 text-right font-semibold">
                    SL đặt
                  </th>
                  {hasPrice && (
                    <>
                      <th scope="col" className="px-2 py-2 text-right font-semibold">
                        Đơn giá
                      </th>
                      <th scope="col" className="px-2 py-2 text-right font-semibold">
                        Thành tiền
                      </th>
                    </>
                  )}
                  <th scope="col" className="px-4 py-2 text-right font-semibold">
                    Đã nhận
                  </th>
                </tr>
              </thead>
              <tbody className="divide-y divide-[var(--line)]">
                {lines.map((l) => (
                  <tr key={l.id} className="align-top">
                    <td className="px-4 py-2.5 text-[var(--muted)]">{l.line_no}</td>
                    <td className="px-2 py-2.5">
                      <p className="font-medium">{l.name}</p>
                      {l.note && <p className="text-xs text-[var(--muted)]">{l.note}</p>}
                    </td>
                    <td className="px-2 py-2.5 text-[var(--muted)]">{l.unit}</td>
                    <td className="px-2 py-2.5 text-right font-semibold">
                      {formatNumber(l.qty_ordered)}
                    </td>
                    {hasPrice && (
                      <>
                        <td className="px-2 py-2.5 text-right text-[var(--muted)]">
                          {l.unit_price != null ? formatNumber(l.unit_price) : ""}
                        </td>
                        <td className="px-2 py-2.5 text-right">
                          {l.unit_price != null
                            ? formatNumber(Number(l.qty_ordered) * Number(l.unit_price))
                            : ""}
                        </td>
                      </>
                    )}
                    <td
                      className={cx(
                        "px-4 py-2.5 text-right",
                        Number(l.qty_received) >= Number(l.qty_ordered)
                          ? "text-emerald-700 dark:text-emerald-300"
                          : "text-[var(--muted)]",
                      )}
                    >
                      {formatNumber(l.qty_received)}
                    </td>
                  </tr>
                ))}
              </tbody>
              {hasPrice && (
                <tfoot className="border-t border-[var(--line)] text-sm">
                  <tr>
                    <td colSpan={5} className="px-4 py-2.5 text-right text-[var(--muted)]">
                      Cộng tiền hàng (chưa VAT)
                    </td>
                    <td className="px-2 py-2.5 text-right font-bold">{formatNumber(amount)}</td>
                    <td />
                  </tr>
                </tfoot>
              )}
            </table>
          </div>
        </Card>
      </div>
      <p className="text-xs text-[var(--muted)]">
        {vi.poStatus[o.status]} · lập lúc {formatDate(o.created_at)}
      </p>
    </section>
  );
}
