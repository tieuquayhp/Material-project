import Link from "next/link";
import { supabaseServer } from "@/lib/supabase/server";
import { vi } from "@/lib/i18n/vi";
import { formatNumber } from "@/lib/format";
import { can, getMe } from "@/lib/data";
import { loadVolume, materialKey, ownerRatio, parseVolumeFilter, suppliedByMaterial, type VolumeRow } from "@/lib/volume";
import { VolumeBar } from "@/components/volume-bar";
import { Card, EmptyState, PageHeader, SectionTitle, cx, statusDot } from "@/components/ui";

const STATUSES = ["draft", "in_review", "approved", "ordered", "delivered", "cancelled"] as const;

const tileCls =
  "flex min-w-0 flex-col gap-2 rounded-xl border border-[var(--line)] bg-[var(--surface)] p-4 transition-colors duration-150 hover:border-[var(--accent)]";
const q3 = (v: number | null) => (v == null ? "—" : formatNumber(Math.round(v * 1000) / 1000));

export default async function OverviewPage() {
  const [sb, me] = await Promise.all([supabaseServer(), getMe()]);
  const seeV = can(me, "volume.view");
  const seeM = can(me, "materials.view");
  const [{ data: companies }, { data: rows }, vol, mats] = await Promise.all([
    sb.from("companies").select("id, code, name").order("code"),
    // chỉ lấy 2 cột nên tải hết phiếu trong phạm vi (< 5.000) là đủ nhanh
    sb.from("requests").select("company_id, status").limit(10000),
    seeV ? loadVolume(parseVolumeFilter({})) : Promise.resolve(null),
    seeM ? sb.from("materials").select("id", { count: "exact", head: true }).eq("is_active", true) : Promise.resolve({ count: null }),
  ]);
  const count = new Map<string, number>();
  for (const r of rows ?? []) {
    for (const k of [`${r.company_id}|${r.status}`, `*|${r.status}`, `${r.company_id}|*`, "*|*"])
      count.set(k, (count.get(k) ?? 0) + 1);
  }
  const n = (c: string, s: string) => count.get(`${c}|${s}`) ?? 0;

  const total = n("*", "*");

  return (
    <section className="flex flex-col gap-4">
      <PageHeader title="Tổng quan" />
      <div className="flex flex-wrap items-baseline justify-between gap-2">
        <h2 className="text-lg font-semibold">Phiếu đề nghị</h2>
        <span className="num text-sm text-[var(--muted)]">Tổng {formatNumber(total)} phiếu</span>
      </div>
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
      {(rows ?? []).length === 0 && <EmptyState>Chưa có phiếu nào.</EmptyState>}

      {(seeV || seeM) && <MaterialStats all={vol?.all ?? null} catalogCount={mats.count ?? null} companies={companies ?? []} />}
    </section>
  );
}

/** Thống kê vật tư: danh mục + lũy kế cấp hàng so với hợp đồng (cùng nguồn với trang Khối lượng) */
function MaterialStats({
  all,
  catalogCount,
  companies,
}: {
  all: VolumeRow[] | null;
  catalogCount: number | null;
  companies: { id: string; code: string; name: string }[];
}) {
  const rows = all ?? [];
  const cnt = (f: string) => rows.filter((r) => r.flag === f).length;
  const total = rows.reduce((a, r) => a + r.amount_cum, 0);
  // giá trị báo nợ lũy kế theo NCC, tách theo từng công ty; NCC giá trị lớn nhất xếp trước
  const ORDER = ["TV", "VD", "MT", "BDH"]; // Tư vấn, Viễn Đông, Miền Trung, Ban điều hành
  const rank = (code: string) => (ORDER.includes(code) ? ORDER.indexOf(code) : ORDER.length);
  const cols = companies.filter((c) => rows.some((r) => r.company_id === c.id)).sort((a, b) => rank(a.code) - rank(b.code) || a.code.localeCompare(b.code));
  const byNcc = new Map<string, { name: string; code: string | null; id: string | null; total: number; byCompany: Map<string, number> }>();
  const colTotal = new Map<string, number>();
  rows.forEach((r) => {
    const k = r.supplier_id ?? `n:${r.ma_ncc ?? r.supplier_name}`;
    const e = byNcc.get(k) ?? { name: r.supplier_name ?? r.ma_ncc ?? "—", code: r.ma_ncc, id: r.supplier_id, total: 0, byCompany: new Map() };
    e.total += r.amount_cum;
    e.byCompany.set(r.company_id, (e.byCompany.get(r.company_id) ?? 0) + r.amount_cum);
    byNcc.set(k, e);
    colTotal.set(r.company_id, (colTotal.get(r.company_id) ?? 0) + r.amount_cum);
  });
  const nccAll = [...byNcc.values()].sort((a, b) => b.total - a.total);
  const TOP_NCC = 10;
  const nccTop = nccAll.slice(0, TOP_NCC);
  const money = (v: number | undefined) => (v ? formatNumber(Math.round(v)) : "—");
  const over = rows
    .filter((r) => r.flag === "over")
    .sort((a, b) => (a.qty_remaining ?? 0) - (b.qty_remaining ?? 0))
    .slice(0, 5);
  // vật tư có KL hợp đồng CĐT: tỉ lệ đã cấp, xếp cao nhất trước
  const supplied = suppliedByMaterial(rows);
  const mats = new Map<string, { name: string; unit: string; owner: number; had: number }>();
  for (const r of rows) {
    const k = materialKey(r);
    if (r.qty_owner && !mats.has(k)) mats.set(k, { name: r.item_name ?? "—", unit: r.unit, owner: r.qty_owner, had: supplied.get(k) ?? 0 });
  }
  const matList = [...mats.values()].sort((a, b) => (ownerRatio(b.had, b.owner) ?? 0) - (ownerRatio(a.had, a.owner) ?? 0));
  const nearOwner = matList.filter((m) => m.had / m.owner >= 0.9);
  // "Cần chú ý": chỉ nêu điều có trong dữ liệu; [tông, nội dung, liên kết]
  const notes: ["o" | "w", string, string][] = [
    ...(cnt("over") ? ([["o", `${formatNumber(cnt("over"))} dòng NCC × vật tư đã vượt khối lượng hợp đồng.`, "/khoi-luong?co=over"]] as ["o", string, string][]) : []),
    ...(cnt("outside_contract") ? ([["w", `${formatNumber(cnt("outside_contract"))} dòng cấp ngoài hợp đồng.`, "/khoi-luong?co=outside_contract"]] as ["w", string, string][]) : []),
    ...nearOwner.map((m): ["o" | "w", string, string] => [m.had / m.owner > 1 ? "o" : "w", `${m.name} đã cấp ${formatNumber(Math.round((m.had / m.owner) * 100))}% khối lượng hợp đồng với chủ đầu tư.`, "/khoi-luong?gr=vt"]),
  ];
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
      {all && (
        <div className="flex flex-col gap-2">
          <h2 className="pt-2 text-lg font-semibold">Cần chú ý</h2>
          {notes.length === 0 ? (
            <p className="text-sm text-[var(--muted)]">Không có cảnh báo.</p>
          ) : (
            notes.slice(0, 8).map(([tone, text, href], i) => (
              <Link
                key={i}
                href={href}
                className={cx("rounded-lg px-3.5 py-3 text-sm font-medium hover:underline", tone === "o" ? "bg-red-500/10 text-[var(--danger)]" : "bg-amber-500/15 text-amber-900 dark:text-amber-200")}
              >
                {text}
              </Link>
            ))
          )}
        </div>
      )}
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
          {matList.length > 0 && (
            <Card className="lg:col-span-2">
              <SectionTitle aside={`${formatNumber(Math.min(matList.length, 8))}/${formatNumber(matList.length)} vật tư`}>Vật tư đã cấp so với hợp đồng chủ đầu tư</SectionTitle>
              <ul className="grid gap-x-10 md:grid-cols-2">
                {matList.slice(0, 8).map((m) => (
                  <li key={m.name} className="grid grid-cols-[minmax(0,1fr)_auto] gap-x-3 gap-y-1.5 border-b border-[var(--line)] py-3">
                    <b className="text-sm">{m.name}</b>
                    <b className="num text-sm">{formatNumber(Math.round((m.had / m.owner) * 100))}%</b>
                    <div className="col-span-2">
                      <VolumeBar line={{ name: m.name, unit: m.unit, had: m.had, now: 0, lim: m.owner }} />
                    </div>
                    <small className="num col-span-2 text-xs text-[var(--muted)]">
                      {q3(m.had)} trên {q3(m.owner)} {m.unit}
                    </small>
                  </li>
                ))}
              </ul>
            </Card>
          )}
          <Card className="lg:col-span-2">
            <SectionTitle aside={nccAll.length > TOP_NCC ? `${formatNumber(TOP_NCC)}/${formatNumber(nccAll.length)} NCC` : `${formatNumber(nccAll.length)} NCC`}>
              Giá trị báo nợ theo NCC
            </SectionTitle>
            <div className="-mx-4 overflow-x-auto px-4">
              <table className="w-full min-w-[420px] text-sm">
                <thead>
                  <tr className="border-b border-[var(--line)] text-left text-xs text-[var(--muted)]">
                    <th className="py-2 pr-3 font-medium">Nhà cung cấp</th>
                    {cols.map((c) => (
                      <th key={c.id} className="px-2 py-2 text-right font-medium whitespace-nowrap" title={c.name}>
                        <Link href={`/khoi-luong?cty=${c.id}`} className="hover:underline">
                          {c.code}
                        </Link>
                      </th>
                    ))}
                    <th className="py-2 pl-2 text-right font-medium">Tổng</th>
                  </tr>
                </thead>
                <tbody>
                  {nccTop.map((n) => (
                    <tr key={n.id ?? n.name} className="border-b border-[var(--line)] last:border-0">
                      <td className="max-w-[16rem] py-2 pr-3">
                        {n.id ? (
                          <Link href={`/khoi-luong?ncc=${n.id}`} className="line-clamp-2 text-[var(--link)] hover:underline">
                            {n.name}
                          </Link>
                        ) : (
                          <span className="line-clamp-2">{n.name}</span>
                        )}
                      </td>
                      {cols.map((c) => (
                        <td key={c.id} className="num px-2 py-2 text-right whitespace-nowrap">
                          {money(n.byCompany.get(c.id))}
                        </td>
                      ))}
                      <td className="num py-2 pl-2 text-right font-semibold whitespace-nowrap">{money(n.total)}</td>
                    </tr>
                  ))}
                </tbody>
                <tfoot>
                  <tr className="border-t border-[var(--line)] font-semibold">
                    <td className="py-2 pr-3">Tổng {nccAll.length > TOP_NCC ? `(${formatNumber(nccAll.length)} NCC)` : ""}</td>
                    {cols.map((c) => (
                      <td key={c.id} className="num px-2 py-2 text-right whitespace-nowrap">
                        {money(colTotal.get(c.id))}
                      </td>
                    ))}
                    <td className="num py-2 pl-2 text-right whitespace-nowrap">{formatNumber(Math.round(total))}</td>
                  </tr>
                </tfoot>
              </table>
            </div>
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
