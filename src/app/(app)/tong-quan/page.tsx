import Link from "next/link";
import { supabaseServer } from "@/lib/supabase/server";
import { vi } from "@/lib/i18n/vi";
import { formatDate, formatNumber } from "@/lib/format";
import { can, getMe } from "@/lib/data";
import { KIND_LABEL, STATUS_LABEL, type ContractKind, type ContractStatus } from "@/lib/contracts";
import { loadVolume, parseVolumeFilter, type VolumeRow } from "@/lib/volume";
import { Card, EmptyState, PageHeader, SectionTitle, cx, statusDot } from "@/components/ui";

const STATUSES = ["draft", "in_review", "approved", "ordered", "delivered", "cancelled"] as const;
const C_STATUSES: ContractStatus[] = ["active", "expiring", "expired", "not_started", "cancelled"];
type CRow = { id: string; contract_no: string; supplier_id: string; supplier_name: string | null; kind: ContractKind; status: ContractStatus; valid_to: string | null };

const tileCls =
  "flex min-w-0 flex-col gap-2 rounded-xl border border-[var(--line)] bg-[var(--surface)] p-4 transition-colors duration-150 hover:border-[var(--accent)]";
const q3 = (v: number | null) => (v == null ? "—" : formatNumber(Math.round(v * 1000) / 1000));

export default async function OverviewPage() {
  const [sb, me] = await Promise.all([supabaseServer(), getMe()]);
  const seeC = can(me, "contracts.view");
  const seeV = can(me, "volume.view");
  const seeM = can(me, "materials.view");
  const [{ data: companies }, { data: rows }, cons, vol, mats] = await Promise.all([
    sb.from("companies").select("id, code, name").order("code"),
    // chỉ lấy 2 cột nên tải hết phiếu trong phạm vi (< 5.000) là đủ nhanh
    sb.from("requests").select("company_id, status").limit(10000),
    seeC
      ? sb.from("supplier_contracts_v").select("id, contract_no, supplier_id, supplier_name, kind, status, valid_to").limit(5000)
      : Promise.resolve({ data: null }),
    seeV ? loadVolume(parseVolumeFilter({})) : Promise.resolve(null),
    seeM ? sb.from("materials").select("id", { count: "exact", head: true }).eq("is_active", true) : Promise.resolve({ count: null }),
  ]);
  const count = new Map<string, number>();
  for (const r of rows ?? []) {
    for (const k of [`${r.company_id}|${r.status}`, `*|${r.status}`, `${r.company_id}|*`, "*|*"])
      count.set(k, (count.get(k) ?? 0) + 1);
  }
  const visible = (companies ?? []).filter((c) => count.get(`${c.id}|*`));
  const n = (c: string, s: string) => count.get(`${c}|${s}`) ?? 0;

  const total = n("*", "*");

  return (
    <section className="flex flex-col gap-4">
      <PageHeader title="Tổng quan">
        <span className="num text-sm text-[var(--muted)]">Tổng {formatNumber(total)} phiếu</span>
      </PageHeader>
      <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-6">
        {STATUSES.map((s) => (
          <Link
            key={s}
            href={`/phieu?status=${s}`}
            className="group flex flex-col gap-2 rounded-xl border border-[var(--line)] bg-[var(--surface)] p-4 transition-colors duration-150 hover:border-[var(--accent)]"
          >
            <span className="flex items-center gap-2 text-[13px] font-medium text-[var(--muted)]">
              <span className={`size-2 rounded-full ${statusDot[s]}`} aria-hidden="true" />
              {vi.status[s]}
            </span>
            <span className="num text-3xl font-bold tracking-tight">{formatNumber(n("*", s))}</span>
          </Link>
        ))}
      </div>
      {visible.length > 0 && (
        <Card flush>
          <div className="border-b border-[var(--line)] px-4 py-3">
            <h2 className="text-base font-semibold">Theo công ty</h2>
          </div>
          <div className="overflow-x-auto">
            <table className="num w-full min-w-[34rem] text-sm sm:min-w-[640px]">
              <thead className="bg-[var(--surface-2)]">
                <tr className="text-left text-xs font-semibold text-[var(--muted)]">
                  <th scope="col" className="sticky left-0 bg-[var(--surface-2)] px-4 py-2.5">
                    Công ty
                  </th>
                  {STATUSES.map((s) => (
                    <th key={s} scope="col" className="px-2 py-2.5 text-right whitespace-nowrap">
                      {vi.status[s]}
                    </th>
                  ))}
                  <th scope="col" className="px-4 py-2.5 text-right">
                    Tổng
                  </th>
                </tr>
              </thead>
              <tbody className="divide-y divide-[var(--line)]">
                {visible.map((c) => (
                  <tr key={c.id} className="hover:bg-[var(--surface-2)]">
                    <th
                      scope="row"
                      className="sticky left-0 bg-[var(--surface)] px-4 py-1 text-left font-semibold"
                    >
                      <span className="sm:hidden">{c.code}</span>
                      <span className="hidden sm:inline">{c.name}</span>
                    </th>
                    {STATUSES.map((s) => {
                      const v = n(c.id, s);
                      return (
                        <td key={s} className="px-1 py-1 text-right">
                          {v ? (
                            <Link
                              href={`/phieu?cty=${c.id}&status=${s}`}
                              className="inline-flex min-h-9 min-w-9 items-center justify-end rounded-md px-2 font-medium text-[var(--link)] hover:bg-[var(--accent-soft)] hover:underline"
                            >
                              {formatNumber(v)}
                            </Link>
                          ) : (
                            <span className="px-2 text-[var(--muted)]/60" aria-label="0">
                              –
                            </span>
                          )}
                        </td>
                      );
                    })}
                    <td className="px-4 py-1 text-right font-bold">{formatNumber(n(c.id, "*"))}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </Card>
      )}
      {(rows ?? []).length === 0 && <EmptyState>Chưa có phiếu nào.</EmptyState>}

      {seeC && <ContractStats rows={(cons.data ?? []) as CRow[]} />}
      {(seeV || seeM) && <MaterialStats all={vol?.all ?? null} catalogCount={mats.count ?? null} />}
    </section>
  );
}

/** Thống kê hợp đồng NCC: theo trạng thái, theo loại, danh sách sắp hết hạn */
function ContractStats({ rows }: { rows: CRow[] }) {
  const byStatus = new Map<string, number>();
  const byKind = new Map<string, number>();
  rows.forEach((c) => {
    byStatus.set(c.status, (byStatus.get(c.status) ?? 0) + 1);
    if (c.status !== "cancelled") byKind.set(c.kind, (byKind.get(c.kind) ?? 0) + 1);
  });
  const live = rows.filter((c) => c.status === "active" || c.status === "expiring");
  const nccLive = new Set(live.map((c) => c.supplier_id)).size;
  const expiring = rows
    .filter((c) => c.status === "expiring")
    .sort((a, b) => (a.valid_to ?? "").localeCompare(b.valid_to ?? ""))
    .slice(0, 5);
  return (
    <div className="flex flex-col gap-3">
      <div className="flex flex-wrap items-baseline justify-between gap-2 pt-2">
        <h2 className="text-lg font-semibold">Hợp đồng nhà cung cấp</h2>
        <Link href="/hop-dong" className="num text-sm text-[var(--link)] hover:underline">
          {formatNumber(rows.length)} hợp đồng · {formatNumber(nccLive)} NCC đang có hiệu lực
        </Link>
      </div>
      <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-5">
        {C_STATUSES.map((s) => (
          <Link key={s} href={`/hop-dong?tt=${s}`} className={tileCls}>
            <span className="flex items-center gap-2 text-[13px] font-medium text-[var(--muted)]">
              <span className={`size-2 rounded-full ${statusDot[s] ?? "bg-red-500"}`} aria-hidden="true" />
              {STATUS_LABEL[s]}
            </span>
            <span className={cx("num text-3xl font-bold tracking-tight", s === "expiring" && (byStatus.get(s) ?? 0) > 0 && "text-amber-600")}>
              {formatNumber(byStatus.get(s) ?? 0)}
            </span>
          </Link>
        ))}
      </div>
      <div className="grid grid-cols-1 gap-3 lg:grid-cols-2">
        <Card>
          <SectionTitle aside="không tính hợp đồng đã huỷ">Theo loại</SectionTitle>
          <ul className="flex flex-col gap-2 text-sm">
            {(Object.keys(KIND_LABEL) as ContractKind[]).map((k) => (
              <li key={k} className="flex justify-between gap-2">
                <span>{KIND_LABEL[k]}</span>
                <span className="num font-semibold">{formatNumber(byKind.get(k) ?? 0)}</span>
              </li>
            ))}
          </ul>
        </Card>
        <Card>
          <SectionTitle>Sắp hết hạn</SectionTitle>
          {expiring.length === 0 ? (
            <p className="text-sm text-[var(--muted)]">Không có hợp đồng nào sắp hết hạn.</p>
          ) : (
            <ul className="flex flex-col gap-2 text-sm">
              {expiring.map((c) => (
                <li key={c.id} className="flex justify-between gap-2">
                  <Link href={`/hop-dong/${c.id}`} className="num line-clamp-2 min-w-0 text-[var(--link)] hover:underline">
                    {c.contract_no} · {c.supplier_name}
                  </Link>
                  <span className="num shrink-0 text-[var(--muted)]">{formatDate(c.valid_to)}</span>
                </li>
              ))}
            </ul>
          )}
        </Card>
      </div>
    </div>
  );
}

/** Thống kê vật tư: danh mục + lũy kế cấp hàng so với hợp đồng (cùng nguồn với trang Khối lượng) */
function MaterialStats({ all, catalogCount }: { all: VolumeRow[] | null; catalogCount: number | null }) {
  const rows = all ?? [];
  const cnt = (f: string) => rows.filter((r) => r.flag === f).length;
  const total = rows.reduce((a, r) => a + r.amount_cum, 0);
  // top vật tư theo giá trị báo nợ lũy kế (cộng mọi NCC, mọi công ty)
  const byItem = new Map<string, { name: string; unit: string; amount: number; qty: number; id: string | null }>();
  rows.forEach((r) => {
    const k = r.material_id ?? `n:${r.name_key ?? r.item_name}`;
    const e = byItem.get(k) ?? { name: r.item_name ?? "—", unit: r.unit, amount: 0, qty: 0, id: r.material_id };
    e.amount += r.amount_cum;
    e.qty += r.qty_supplied_cum;
    byItem.set(k, e);
  });
  const top = [...byItem.values()].sort((a, b) => b.amount - a.amount).slice(0, 5);
  const over = rows
    .filter((r) => r.flag === "over")
    .sort((a, b) => (a.qty_remaining ?? 0) - (b.qty_remaining ?? 0))
    .slice(0, 5);
  // [nhãn, giá trị, liên kết, màu chữ, rộng gấp đôi trên điện thoại]
  const tiles: [string, string, string | null, string?, boolean?][] = [
    ...(catalogCount != null ? ([["Vật tư trong danh mục", formatNumber(catalogCount), "/vat-tu"]] as [string, string, string][]) : []),
    ...(all
      ? ([
          ["Dòng NCC × vật tư", formatNumber(rows.length), "/khoi-luong"],
          ["Vượt hợp đồng", formatNumber(cnt("over")), "/khoi-luong?co=over", cnt("over") > 0 ? "text-red-600" : undefined],
          ["Ngoài hợp đồng", formatNumber(cnt("outside_contract")), "/khoi-luong?co=outside_contract", cnt("outside_contract") > 0 ? "text-amber-600" : undefined],
          ["Giá trị báo nợ lũy kế", formatNumber(Math.round(total)), "/khoi-luong", undefined, true],
        ] as [string, string, string, string?, boolean?][])
      : []),
  ];
  return (
    <div className="flex flex-col gap-3">
      <h2 className="pt-2 text-lg font-semibold">Vật tư</h2>
      <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-5">
        {tiles.map(([k, v, href, tone, wide]) => (
          <Link key={k} href={href ?? "#"} className={cx(tileCls, wide && "col-span-2 sm:col-span-1")}>
            <span className="text-[13px] font-medium text-[var(--muted)]">{k}</span>
            <span className={cx("num text-2xl font-bold tracking-tight [overflow-wrap:anywhere] sm:text-3xl", tone)}>{v}</span>
          </Link>
        ))}
      </div>
      {all && rows.length > 0 && (
        <div className="grid grid-cols-1 gap-3 lg:grid-cols-2">
          <Card>
            <SectionTitle aside="mọi NCC, mọi công ty">Giá trị báo nợ lớn nhất</SectionTitle>
            <ul className="flex flex-col gap-2 text-sm">
              {top.map((t) => (
                <li key={t.name + t.unit} className="flex justify-between gap-2">
                  {t.id ? (
                    <Link href={`/khoi-luong?vt=${t.id}`} className="line-clamp-2 min-w-0 text-[var(--link)] hover:underline">
                      {t.name}
                    </Link>
                  ) : (
                    <span className="line-clamp-2 min-w-0">{t.name}</span>
                  )}
                  <span className="num shrink-0 text-right">
                    <b>{formatNumber(Math.round(t.amount))}</b>
                    <span className="block text-xs text-[var(--muted)]">
                      {q3(t.qty)} {t.unit}
                    </span>
                  </span>
                </li>
              ))}
            </ul>
          </Card>
          <Card>
            <SectionTitle>Vượt hợp đồng nhiều nhất</SectionTitle>
            {over.length === 0 ? (
              <p className="text-sm text-[var(--muted)]">Không có vật tư nào vượt hợp đồng.</p>
            ) : (
              <ul className="flex flex-col gap-2 text-sm">
                {over.map((r, i) => {
                  const href = r.supplier_id && r.material_id ? `/khoi-luong/${r.supplier_id}/${r.material_id}` : null;
                  const label = `${r.item_name} · ${r.supplier_name} · ${r.company_code}`;
                  return (
                    <li key={i} className="flex justify-between gap-2">
                      {href ? (
                        <Link href={href} className="line-clamp-2 min-w-0 text-[var(--link)] hover:underline">
                          {label}
                        </Link>
                      ) : (
                        <span className="line-clamp-2 min-w-0">{label}</span>
                      )}
                      <span className="num shrink-0 font-semibold text-red-600">
                        {q3(r.qty_remaining)} {r.unit}
                      </span>
                    </li>
                  );
                })}
              </ul>
            )}
          </Card>
        </div>
      )}
    </div>
  );
}
