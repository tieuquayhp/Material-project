import { Fragment } from "react";
import Link from "next/link";
import { supabaseServer } from "@/lib/supabase/server";
import { allCompanies, can, getMe } from "@/lib/data";
import { NoAccess } from "@/components/no-access";
import { Verdict, VolumeBar } from "@/components/volume-bar";
import { formatDate, formatNumber } from "@/lib/format";
import { FLAG_LABEL, loadVolume, materialKey, ownerRatio, parseVolumeFilter, suppliedByMaterial, volumeQuery, type VolumeFlag, type VolumeRow } from "@/lib/volume";
import { Icon } from "@/components/icons";
import { MobileFilters } from "@/components/mobile-filters";
import { Alert, Button, Card, EmptyState, PageHeader, SectionTitle, StatusBadge, buttonCls, cx, inputCls } from "@/components/ui";
import { SupplierMultiSelect } from "@/components/supplier-multi-select";
import { LiveSearchForm } from "@/components/live-search-form";

export const metadata = { title: "Khối lượng" };
type SP = Promise<Record<string, string | string[] | undefined>>;
const PAGE = 50;
const GROUP_PAGE = 15;

const n = (v: number | null) => (v == null ? "—" : formatNumber(Math.round(v * 1000) / 1000));
const pct = (v: number | null) => (v == null ? "—" : `${(Math.round(v * 1000) / 10).toLocaleString("vi-VN")}%`);
const detailHref = (r: VolumeRow, qs: string) =>
  r.supplier_id && r.material_id ? `/khoi-luong/${r.supplier_id}/${r.material_id}${qs ? `?${qs}` : ""}` : null;

export default async function VolumePage({ searchParams }: { searchParams: SP }) {
  const sp = await searchParams;
  const me = await getMe();
  if (!can(me, "volume.view")) return <NoAccess what="dashboard khối lượng" />;
  const f = parseVolumeFilter(sp);
  const page = Math.max(1, Number(sp.page ?? 1) || 1);
  const sb = await supabaseServer();
  const [{ all, rows, error }, sups, comps, cons, expiring, recent] = await Promise.all([
    loadVolume(f),
    sb.from("suppliers").select("id, name").order("name").limit(5000),
    sb.from("companies").select("id, code, name").eq("is_active", true).order("code"),
    can(me, "contracts.view")
      ? sb.from("supplier_contracts_v").select("id, contract_no, supplier_name").neq("status", "cancelled").order("contract_no")
      : Promise.resolve({ data: [] as { id: string; contract_no: string; supplier_name: string }[] }),
    can(me, "contracts.view")
      ? sb.from("supplier_contracts_v").select("id, contract_no, supplier_name, valid_to").eq("status", "expiring").order("valid_to").limit(5)
      : Promise.resolve({ data: [] as { id: string; contract_no: string; supplier_name: string; valid_to: string }[] }),
    sb
      .from("tracking_supply_events")
      .select("id, seq_cum, request_no, request_date, supplier_name, companies(code)")
      .eq("state", "active")
      .order("request_date", { ascending: false, nullsFirst: false })
      .limit(5),
  ]);
  const seesAll = allCompanies(me) || me?.seesAll;
  const qs = volumeQuery(f);
  const period = !!(f.tu || f.den);
  const count = (fl: VolumeFlag) => all.filter((r) => r.flag === fl).length;
  const totalAmount = rows.reduce((a, r) => a + r.amount_cum, 0);
  const supByMat = suppliedByMaterial(rows);
  const ratioOf = (r: VolumeRow) => ownerRatio(supByMat.get(materialKey(r)) ?? 0, r.qty_owner);
  type Group = { key: string; title: string; sub: string; unit: string; rows: VolumeRow[]; amount: number; supplied: number; ordered: number; contract: number | null; owner: number | null };
  const groups: Group[] = [];
  if (f.gr) {
    const idx = new Map<string, Group>();
    for (const r of rows) {
      const key = f.gr === "ncc" ? (r.supplier_id ?? r.supplier_name ?? "") : materialKey(r);
      let g = idx.get(key);
      if (!g) {
        g = { key, title: (f.gr === "ncc" ? r.supplier_name : r.item_name) ?? "—", sub: "", unit: f.gr === "vt" ? r.unit : "", rows: [], amount: 0, supplied: 0, ordered: 0, contract: 0, owner: f.gr === "vt" ? r.qty_owner : null };
        idx.set(key, g);
        groups.push(g);
      }
      g.rows.push(r);
      g.amount += r.amount_cum;
      g.supplied += r.qty_supplied_cum;
      g.ordered += r.qty_ordered;
      // tổng hợp đồng NCC chỉ có nghĩa khi mọi dòng đều có số và không "không giới hạn"
      g.contract = g.contract == null || r.qty_contract == null || r.flag === "unlimited" ? null : g.contract + r.qty_contract;
    }
    groups.sort((a, b) => a.title.localeCompare(b.title, "vi"));
    groups.forEach((g) => (g.sub = f.gr === "ncc" ? `${formatNumber(g.rows.length)} dòng vật tư` : `${formatNumber(g.rows.length)} dòng NCC × công ty`));
  }
  const pages = Math.max(1, Math.ceil((f.gr ? groups.length : rows.length) / (f.gr ? GROUP_PAGE : PAGE)));
  const shown = f.gr ? rows : rows.slice((page - 1) * PAGE, page * PAGE);
  const shownGroups = groups.slice((page - 1) * GROUP_PAGE, page * GROUP_PAGE);
  const link = (patch: Record<string, string>) => {
    const u = new URLSearchParams(qs);
    Object.entries(patch).forEach(([k, v]) => (v ? u.set(k, v) : u.delete(k)));
    return `?${u.toString()}`;
  };
  const filtered = !!qs;

  const ratioCell = (v: number | null) => <span className={cx(v != null && v > 1 && "font-semibold text-red-600")}>{pct(v)}</span>;
  const card = (r: VolumeRow) => {
    const href = detailHref(r, qs);
    const body = (
      <div className={cx("flex flex-col gap-2 rounded-xl border bg-[var(--surface)] p-3", r.flag === "over" ? "border-red-500/40" : "border-[var(--line)]")}>
        <div className="flex items-start justify-between gap-2">
          <div className="min-w-0">
            <p className="font-semibold break-words">{r.item_name}</p>
            <p className="text-xs text-[var(--muted)] break-words">
              {r.supplier_name} · {r.company_code}
            </p>
          </div>
          <StatusBadge status={r.flag} label={FLAG_LABEL[r.flag]} />
        </div>
        <dl className="num grid grid-cols-3 gap-2 text-xs">
          <div>
            <dt className="text-[var(--muted)]">Lũy kế cấp</dt>
            <dd className="text-sm font-semibold">{n(r.qty_supplied_cum)}</dd>
          </div>
          <div>
            <dt className="text-[var(--muted)]">Hợp đồng</dt>
            <dd className="text-sm font-semibold">{r.flag === "unlimited" ? "∞" : n(r.qty_contract)}</dd>
          </div>
          <div>
            <dt className="text-[var(--muted)]">Còn lại</dt>
            <dd className={cx("text-sm font-semibold", (r.qty_remaining ?? 0) < 0 && "text-red-600")}>{n(r.qty_remaining)}</dd>
          </div>
          <div>
            <dt className="text-[var(--muted)]">Đã đặt</dt>
            <dd>{n(r.qty_ordered)}</dd>
          </div>
          <div>
            <dt className="text-[var(--muted)]">HĐ CĐT</dt>
            <dd>{n(r.qty_owner)}</dd>
          </div>
          <div>
            <dt className="text-[var(--muted)]">Tỉ lệ cấp / CĐT</dt>
            <dd>{ratioCell(ratioOf(r))}</dd>
          </div>
          {period && (
            <div>
              <dt className="text-[var(--muted)]">Trong kỳ</dt>
              <dd>{n(r.qty_in_period)}</dd>
            </div>
          )}
          <div>
            <dt className="text-[var(--muted)]">Giá trị</dt>
            <dd>{formatNumber(Math.round(r.amount_cum))}</dd>
          </div>
        </dl>
        {r.qty_contract != null && r.qty_contract > 0 && r.flag !== "unlimited" && (
          <VolumeBar line={{ name: r.item_name ?? "", unit: r.unit, had: r.qty_supplied_cum, now: 0, lim: r.qty_contract }} />
        )}
      </div>
    );
    return href ? <Link href={href}>{body}</Link> : body;
  };
  const tableRow = (r: VolumeRow, i: number) => {
    const href = detailHref(r, qs);
    return (
      <tr key={i} className={cx("border-b border-[var(--line)] last:border-0", r.flag === "over" && "bg-red-500/5")}>
        <td className={cx("px-3 py-2", f.gr === "ncc" && "pl-6")}>{r.supplier_name}</td>
        <td className={cx("px-3 py-2", f.gr === "vt" && "pl-6")}>
          {href ? (
            <Link href={href} className="text-[var(--link)] underline-offset-2 hover:underline">
              {r.item_name}
            </Link>
          ) : (
            r.item_name
          )}
        </td>
        <td className="px-3 py-2">{r.company_code}</td>
        <td className="px-3 py-2">{r.unit}</td>
        {period && <td className="num px-3 py-2 text-right">{n(r.qty_in_period)}</td>}
        <td className="num px-3 py-2 text-right font-semibold">{n(r.qty_supplied_cum)}</td>
        <td className="num px-3 py-2 text-right">{formatNumber(Math.round(r.amount_cum))}</td>
        <td className="num px-3 py-2 text-right">{n(r.qty_ordered)}</td>
        <td className="num px-3 py-2 text-right">{r.flag === "unlimited" ? "Không giới hạn" : n(r.qty_contract)}</td>
        <td className={cx("num px-3 py-2 text-right", (r.qty_remaining ?? 0) < 0 && "font-semibold text-red-600")}>{n(r.qty_remaining)}</td>
        <td className="num px-3 py-2 text-right">{n(r.qty_owner)}</td>
        <td className="num px-3 py-2 text-right">{ratioCell(ratioOf(r))}</td>
        <td className="px-3 py-2">
          <StatusBadge status={r.flag} label={FLAG_LABEL[r.flag]} />
        </td>
      </tr>
    );
  };

  return (
    <section className="flex flex-col gap-4">
      <PageHeader title="Khối lượng">
        <a href={`/api/khoi-luong/xlsx${qs ? `?${qs}` : ""}`} className={buttonCls("ghost")}>
          <Icon name="download" /> Xuất Excel
        </a>
      </PageHeader>

      <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
        {(
          [
            ["Dòng NCC × vật tư", formatNumber(all.length), ""],
            ["Vượt hợp đồng", formatNumber(count("over")), "over"],
            ["Ngoài hợp đồng", formatNumber(count("outside_contract")), "outside_contract"],
            ["Giá trị báo nợ (đang lọc)", formatNumber(Math.round(totalAmount)), "", true],
          ] as [string, string, string, boolean?][]
        ).map(([k, v, co, wide]) => {
          const body = (
            <>
              <span className="text-xs font-semibold text-[var(--muted)]">{k}</span>
              <span className={cx("num text-xl font-bold tracking-tight [overflow-wrap:anywhere] sm:text-2xl", co === "over" && Number(v) > 0 && "text-red-600")}>{v}</span>
            </>
          );
          const cls = cx("flex min-w-0 flex-col gap-1 rounded-xl border border-[var(--line)] bg-[var(--surface)] p-4", wide && "col-span-2 sm:col-span-1");
          return co ? (
            <Link key={k} href={link({ co, page: "" })} className={cx(cls, "hover:border-[var(--accent)]")}>
              {body}
            </Link>
          ) : (
            <div key={k} className={cls}>
              {body}
            </div>
          );
        })}
      </div>

      <LiveSearchForm role="search" className="grid grid-cols-1 gap-2 rounded-xl border border-[var(--line)] bg-[var(--surface)] p-3 sm:grid-cols-2 lg:grid-cols-4">
        {f.vt && <input type="hidden" name="vt" value={f.vt} />}
        <input name="q" type="search" defaultValue={f.q} placeholder="Tìm NCC, vật tư…" className={inputCls} aria-label="Tìm" />
        <MobileFilters active={[f.ncc.length > 0, f.cty, f.hd, f.co, f.tu, f.den, f.gr].filter(Boolean).length}>
          <SupplierMultiSelect suppliers={sups.data ?? []} value={f.ncc} />
          {seesAll && (
            <select name="cty" defaultValue={f.cty} className={inputCls} aria-label="Công ty">
              <option value="">Mọi công ty</option>
              {(comps.data ?? []).map((c) => (
                <option key={c.id} value={c.id}>
                  {c.name}
                </option>
              ))}
            </select>
          )}
          {(cons.data ?? []).length > 0 && (
            <select name="hd" defaultValue={f.hd} className={inputCls} aria-label="Hợp đồng">
              <option value="">Mọi hợp đồng</option>
              {(cons.data ?? []).map((c) => (
                <option key={c.id} value={c.id}>
                  {c.contract_no} · {c.supplier_name}
                </option>
              ))}
            </select>
          )}
          <select name="gr" defaultValue={f.gr} className={inputCls} aria-label="Nhóm theo">
            <option value="">Không nhóm</option>
            <option value="ncc">Nhóm theo nhà cung cấp</option>
            <option value="vt">Nhóm theo vật tư</option>
          </select>
          <select name="co" defaultValue={f.co} className={inputCls} aria-label="Cảnh báo">
            <option value="">Mọi trạng thái</option>
            {(Object.entries(FLAG_LABEL) as [VolumeFlag, string][]).map(([k, v]) => (
              <option key={k} value={k}>
                {v}
              </option>
            ))}
          </select>
          <label className="flex items-center gap-2 text-sm text-[var(--muted)]">
            Từ
            <input type="date" name="tu" defaultValue={f.tu} className={inputCls} />
          </label>
          <label className="flex items-center gap-2 text-sm text-[var(--muted)]">
            Đến
            <input type="date" name="den" defaultValue={f.den} className={inputCls} />
          </label>
        </MobileFilters>
        <div className="flex items-center gap-2">
          <Button type="submit" variant="primary" icon="filter">
            Lọc
          </Button>
          {filtered && (
            <Link href="/khoi-luong" className={buttonCls("ghost")}>
              Xoá lọc
            </Link>
          )}
        </div>
      </LiveSearchForm>
      {period && (
        <Alert tone="warn">
          Đang lọc kỳ {f.tu ? formatDate(f.tu) : "…"} – {f.den ? formatDate(f.den) : "…"}: “Trong kỳ” là khối lượng phát sinh trong kỳ, “Lũy kế” tính
          đến cuối kỳ, “Đã đặt” là đơn đặt trong kỳ.
        </Alert>
      )}
      {error && <Alert>Không tải được số liệu khối lượng.</Alert>}
      {!error && all.length > 0 && (
        <Verdict
          tone={count("over") ? "o" : count("outside_contract") ? "w" : ""}
          headline={
            count("over") || count("outside_contract")
              ? [count("over") ? `${n(count("over"))} dòng vượt hợp đồng` : "", count("outside_contract") ? `${n(count("outside_contract"))} dòng ngoài hợp đồng` : ""].filter(Boolean).join("; ")
              : "Tất cả vật tư còn trong khối lượng hợp đồng"
          }
          hint={count("over") || count("outside_contract") ? "Lọc theo trạng thái để xem từng dòng cần xử lý." : "Không có dòng nào cần xem xét thêm."}
        />
      )}

      {shown.length === 0 ? (
        <EmptyState>
          {filtered ? "Không có dòng nào khớp bộ lọc." : "Chưa có số liệu. Nạp tracking ở Quản trị > Nạp tracking để có lũy kế đã cấp."}
        </EmptyState>
      ) : (
        <>
          {/* điện thoại: dạng thẻ */}
          <ul className="flex flex-col gap-2 sm:hidden">
            {f.gr
              ? shownGroups.flatMap((g) => [
                  <li key={`g-${g.key}`} className="mt-2 rounded-lg bg-[var(--surface-2)] px-3 py-2 text-sm">
                    <p className="font-semibold break-words">{g.title}</p>
                    <p className="num text-xs text-[var(--muted)]">
                      {g.sub} · Giá trị {formatNumber(Math.round(g.amount))}
                      {f.gr === "vt" && ` · Cấp ${n(g.supplied)} ${g.unit}${g.owner != null ? ` / HĐ CĐT ${n(g.owner)} (${pct(ownerRatio(g.supplied, g.owner))})` : ""}`}
                    </p>
                  </li>,
                  ...g.rows.map((r, i) => <li key={`${g.key}-${i}`}>{card(r)}</li>),
                ])
              : shown.map((r, i) => <li key={i}>{card(r)}</li>)}
          </ul>

          {/* máy tính: dạng bảng */}
          <Card flush className="hidden sm:block">
            <div className="overflow-x-auto">
              <table className="w-full text-sm">
                <thead className="text-left text-xs text-[var(--muted)]">
                  <tr className="border-b border-[var(--line)]">
                    <th className="px-3 py-2 font-semibold">Nhà cung cấp</th>
                    <th className="px-3 py-2 font-semibold">Vật tư</th>
                    <th className="px-3 py-2 font-semibold">Cty</th>
                    <th className="px-3 py-2 font-semibold">ĐVT</th>
                    {period && <th className="px-3 py-2 text-right font-semibold">Trong kỳ</th>}
                    <th className="px-3 py-2 text-right font-semibold">Lũy kế cấp</th>
                    <th className="px-3 py-2 text-right font-semibold">Giá trị báo nợ</th>
                    <th className="px-3 py-2 text-right font-semibold">Đã đặt</th>
                    <th className="px-3 py-2 text-right font-semibold">Hợp đồng</th>
                    <th className="px-3 py-2 text-right font-semibold">Còn lại</th>
                    <th className="px-3 py-2 text-right font-semibold">KL HĐ với CĐT</th>
                    <th
                      className="px-3 py-2 text-right font-semibold"
                      title="Tổng đã cấp của vật tư (mọi nhà cung cấp, mọi công ty theo bộ lọc hiện tại) chia KL hợp đồng với chủ đầu tư"
                    >
                      Tỉ lệ cấp / HĐ CĐT
                    </th>
                    <th className="px-3 py-2 font-semibold">Trạng thái</th>
                  </tr>
                </thead>
                <tbody>
                  {f.gr
                    ? shownGroups.map((g) => (
                        <Fragment key={g.key}>
                          <tr className="border-b border-[var(--line)] bg-[var(--surface-2)] font-semibold">
                            <td className="px-3 py-2" colSpan={3}>
                              {g.title}
                              <span className="ml-2 text-xs font-normal text-[var(--muted)]">{g.sub}</span>
                            </td>
                            <td className="px-3 py-2">{g.unit}</td>
                            {period && <td />}
                            <td className="num px-3 py-2 text-right">{f.gr === "vt" ? n(g.supplied) : ""}</td>
                            <td className="num px-3 py-2 text-right">{formatNumber(Math.round(g.amount))}</td>
                            <td className="num px-3 py-2 text-right">{f.gr === "vt" ? n(g.ordered) : ""}</td>
                            <td className="num px-3 py-2 text-right">{f.gr === "vt" ? n(g.contract) : ""}</td>
                            <td />
                            <td className="num px-3 py-2 text-right">{f.gr === "vt" ? n(g.owner) : ""}</td>
                            <td className="num px-3 py-2 text-right">{f.gr === "vt" ? ratioCell(ownerRatio(g.supplied, g.owner)) : ""}</td>
                            <td />
                          </tr>
                          {g.rows.map((r, i) => tableRow(r, i))}
                        </Fragment>
                      ))
                    : shown.map((r, i) => tableRow(r, i))}
                </tbody>
              </table>
            </div>
          </Card>
          {pages > 1 && (
            <nav aria-label="Phân trang" className="flex items-center justify-center gap-2 text-sm">
              {page > 1 && (
                <Link className={buttonCls("ghost")} href={link({ page: String(page - 1) })}>
                  <Icon name="left" /> Trước
                </Link>
              )}
              <span className="num px-2 text-[var(--muted)]">
                Trang <b className="text-[var(--fg)]">{page}</b>/{pages}
              </span>
              {page < pages && (
                <Link className={buttonCls("ghost")} href={link({ page: String(page + 1) })}>
                  Sau <Icon name="right" />
                </Link>
              )}
            </nav>
          )}
        </>
      )}

      <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
        {(expiring.data ?? []).length > 0 && (
          <Card>
            <SectionTitle>Hợp đồng sắp hết hạn</SectionTitle>
            <ul className="flex flex-col gap-1 text-sm">
              {(expiring.data ?? []).map((c) => (
                <li key={c.id} className="flex justify-between gap-2">
                  <Link href={`/hop-dong/${c.id}`} className="num truncate text-[var(--link)] hover:underline">
                    {c.contract_no} · {c.supplier_name}
                  </Link>
                  <span className="num shrink-0 text-[var(--muted)]">{formatDate(c.valid_to)}</span>
                </li>
              ))}
            </ul>
          </Card>
        )}
        {(recent.data ?? []).length > 0 && (
          <Card>
            <SectionTitle>Lần cấp hàng gần đây</SectionTitle>
            <ul className="flex flex-col gap-1 text-sm">
              {((recent.data ?? []) as unknown as { id: string; seq_cum: number; request_no: string; request_date: string | null; supplier_name: string; companies: { code: string } | null }[]).map((e) => (
                <li key={e.id} className="flex justify-between gap-2">
                  <span className="truncate">
                    {e.supplier_name} · {e.companies?.code} · lần {e.seq_cum}
                    {e.request_no ? ` · ${e.request_no}` : ""}
                  </span>
                  <span className="num shrink-0 text-[var(--muted)]">{formatDate(e.request_date)}</span>
                </li>
              ))}
            </ul>
          </Card>
        )}
      </div>
    </section>
  );
}
