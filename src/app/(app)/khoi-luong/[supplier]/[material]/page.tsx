import Link from "next/link";
import { notFound } from "next/navigation";
import { supabaseServer } from "@/lib/supabase/server";
import { can, getMe } from "@/lib/data";
import { NoAccess } from "@/components/no-access";
import { formatDate, formatNumber } from "@/lib/format";
import { FLAG_LABEL, loadVolume, parseVolumeFilter, volumeQuery } from "@/lib/volume";
import { Card, PageHeader, SectionTitle, StatusBadge, cx } from "@/components/ui";

export const metadata = { title: "Chi tiết khối lượng" };
type SP = Promise<Record<string, string | string[] | undefined>>;
type Line = {
  id: string;
  company_id: string;
  round_no: number;
  item_name: string;
  unit: string;
  doc_date: string | null;
  qty_period: number;
  qty_cum: number;
  amount_period: number;
  amount_cum: number;
  companies: { code: string; name: string } | null;
};
const n = (v: number | null | undefined) => (v == null ? "—" : formatNumber(Math.round(Number(v) * 1000) / 1000));

/** Các dòng báo nợ (theo đợt) và đơn đặt hàng tạo nên con số của một vật tư, chia theo công ty */
export default async function VolumeDetailPage({ params, searchParams }: { params: Promise<{ supplier: string; material: string }>; searchParams: SP }) {
  const { supplier, material } = await params;
  const me = await getMe();
  if (!can(me, "volume.view")) return <NoAccess what="dashboard khối lượng" />;
  const sp = await searchParams;
  const f = { ...parseVolumeFilter(sp), ncc: [supplier], vt: material, hd: "", co: "", q: "" };
  const sb = await supabaseServer();
  const [{ data: s }, { data: m }, sum, lines, pos] = await Promise.all([
    sb.from("suppliers").select("id, name").eq("id", supplier).maybeSingle(),
    sb.from("materials").select("id, code, name, unit").eq("id", material).maybeSingle(),
    loadVolume(f),
    sb
      .from("tracking_debit_lines")
      .select("id, company_id, round_no, item_name, unit, doc_date, qty_period, qty_cum, amount_period, amount_cum, companies(code, name)")
      .eq("supplier_id", supplier)
      .eq("material_id", material)
      .eq("state", "active")
      .order("round_no")
      .order("occurrence"),
    sb
      .from("purchase_order_lines")
      .select("id, qty_ordered, qty_received, purchase_orders!inner(id, po_no, order_date, status, company_id, supplier_id, companies(code))")
      .eq("material_id", material)
      .eq("purchase_orders.supplier_id", supplier)
      .neq("purchase_orders.status", "cancelled"),
  ]);
  if (!s || !m) notFound();
  const all = (lines.data ?? []) as unknown as Line[];
  const shownLines = all.filter((l) => (!f.cty || l.company_id === f.cty) && (!f.den || !l.doc_date || l.doc_date <= f.den));
  const byCompany = Array.from(new Set(shownLines.map((l) => l.companies?.code ?? ""))).sort();
  type Po = { id: string; qty_ordered: number; qty_received: number; purchase_orders: { id: string; po_no: string; order_date: string; company_id: string; companies: { code: string } | null } };
  const poRows = ((pos.data ?? []) as unknown as Po[]).filter((p) => !f.cty || p.purchase_orders.company_id === f.cty);
  const back = volumeQuery({ ...parseVolumeFilter(sp) });

  return (
    <section className="flex flex-col gap-4">
      <PageHeader title={m.name} back={{ href: `/khoi-luong${back ? `?${back}` : ""}`, label: "Khối lượng" }} />
      <p className="-mt-2 text-sm text-[var(--muted)]">
        {s.name}
        {m.code ? ` · mã ${m.code}` : ""} · ĐVT {m.unit}
      </p>

      <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
        {sum.rows.map((r) => (
          <Card key={r.company_id} className={cx(r.flag === "over" && "border-red-500/40")}>
            <div className="mb-2 flex items-center justify-between gap-2">
              <span className="font-semibold">{r.company_code}</span>
              <StatusBadge status={r.flag} label={FLAG_LABEL[r.flag]} />
            </div>
            <dl className="num grid grid-cols-2 gap-y-1 text-sm">
              <dt className="text-[var(--muted)]">Lũy kế đã cấp</dt>
              <dd className="text-right font-semibold">{n(r.qty_supplied_cum)}</dd>
              <dt className="text-[var(--muted)]">Giá trị báo nợ</dt>
              <dd className="text-right">{formatNumber(Math.round(r.amount_cum))}</dd>
              <dt className="text-[var(--muted)]">Đã đặt</dt>
              <dd className="text-right">{n(r.qty_ordered)}</dd>
              <dt className="text-[var(--muted)]">Hợp đồng</dt>
              <dd className="text-right">{r.flag === "unlimited" ? "Không giới hạn" : n(r.qty_contract)}</dd>
              <dt className="text-[var(--muted)]">Còn lại</dt>
              <dd className={cx("text-right", (r.qty_remaining ?? 0) < 0 && "font-semibold text-red-600")}>{n(r.qty_remaining)}</dd>
            </dl>
          </Card>
        ))}
      </div>

      {byCompany.map((code) => {
        const ls = shownLines.filter((l) => (l.companies?.code ?? "") === code);
        return (
          <Card flush key={code}>
            <div className="p-4 pb-0">
              <SectionTitle aside={`${ls.length} dòng báo nợ`}>Các đợt báo nợ · {ls[0]?.companies?.name ?? code}</SectionTitle>
            </div>
            <div className="overflow-x-auto">
              <table className="w-full min-w-[34rem] text-sm whitespace-nowrap sm:min-w-0 sm:whitespace-normal">
                <thead className="text-left text-xs text-[var(--muted)]">
                  <tr className="border-b border-[var(--line)]">
                    <th className="px-3 py-2 sm:px-4 font-semibold">Đợt</th>
                    <th className="px-3 py-2 sm:px-4 font-semibold">Ngày</th>
                    <th className="hidden px-3 py-2 sm:px-4 font-semibold sm:table-cell">Tên trong tracking</th>
                    <th className="px-3 py-2 sm:px-4 text-right font-semibold">KL đợt</th>
                    <th className="px-3 py-2 sm:px-4 text-right font-semibold">KL lũy kế</th>
                    <th className="px-3 py-2 sm:px-4 text-right font-semibold">Giá trị đợt</th>
                    <th className="px-3 py-2 sm:px-4 text-right font-semibold">Giá trị lũy kế</th>
                  </tr>
                </thead>
                <tbody>
                  {ls.map((l) => (
                    <tr key={l.id} className="border-b border-[var(--line)] last:border-0">
                      <td className="num px-3 py-2 sm:px-4">{l.round_no}</td>
                      <td className="num px-3 py-2 sm:px-4">{formatDate(l.doc_date) || "—"}</td>
                      <td className="hidden px-3 py-2 sm:px-4 sm:table-cell">{l.item_name}</td>
                      <td className="num px-3 py-2 sm:px-4 text-right">{n(l.qty_period)}</td>
                      <td className="num px-3 py-2 sm:px-4 text-right">{n(l.qty_cum)}</td>
                      <td className="num px-3 py-2 sm:px-4 text-right">{formatNumber(Math.round(Number(l.amount_period)))}</td>
                      <td className="num px-3 py-2 sm:px-4 text-right">{formatNumber(Math.round(Number(l.amount_cum)))}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </Card>
        );
      })}

      <Card>
        <SectionTitle aside={`${poRows.length} dòng`}>Đơn đặt hàng</SectionTitle>
        {poRows.length === 0 ? (
          <p className="text-sm text-[var(--muted)]">Chưa có đơn đặt hàng vật tư này.</p>
        ) : (
          <ul className="flex flex-col gap-1 text-sm">
            {poRows.map((p) => (
              <li key={p.id} className="flex flex-wrap justify-between gap-2">
                <Link href={`/don-dat-hang/${p.purchase_orders.id}`} className="num text-[var(--link)] hover:underline">
                  {p.purchase_orders.po_no} · {p.purchase_orders.companies?.code}
                </Link>
                <span className="num text-[var(--muted)]">
                  {formatDate(p.purchase_orders.order_date)} · đặt {n(p.qty_ordered)} · đã nhận {n(p.qty_received)}
                </span>
              </li>
            ))}
          </ul>
        )}
      </Card>
    </section>
  );
}
