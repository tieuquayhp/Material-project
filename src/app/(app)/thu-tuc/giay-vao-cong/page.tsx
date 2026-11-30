import Link from "next/link";
import { supabaseServer } from "@/lib/supabase/server";
import { can, getFilterLists, getMe } from "@/lib/data";
import { NoAccess } from "@/components/no-access";
import { gateStatusDot, type GatePassStatus } from "@/lib/gate-pass-types";
import { formatDate, formatNumber } from "@/lib/format";
import { vi } from "@/lib/i18n/vi";
import { Icon } from "@/components/icons";
import { ThuTucTabs } from "@/components/thu-tuc-tabs";
import { LiveSearchForm } from "@/components/live-search-form";
import {
  Alert,
  Button,
  EmptyState,
  LinkButton,
  PageHeader,
  RowList,
  StatusBadge,
  buttonCls,
  inputCls,
  rowLinkCls,
} from "@/components/ui";

type Row = {
  id: string;
  pass_no: string;
  bring_in_from: string;
  bring_in_to: string;
  status: GatePassStatus;
  companies: { name: string } | null;
  suppliers: { name: string } | null;
  gate_pass_items: { name: string }[];
  gate_pass_vehicles: { plate_no: string; is_crane: boolean }[];
};
type SP = Promise<Record<string, string | undefined>>;

const PAGE = 50;

export default async function GatePassListPage({ searchParams }: { searchParams: SP }) {
  const sp = await searchParams;
  const [me, catalog, sb] = await Promise.all([getMe(), getFilterLists(), supabaseServer()]);
  const q = (sp.q ?? "").trim();
  const page = Math.max(1, Number(sp.page ?? 1));
  const today = new Date(Date.now() + 7 * 3600e3).toISOString().slice(0, 10);

  let query = sb
    .from("gate_passes")
    .select(
      "id, pass_no, bring_in_from, bring_in_to, status, companies(name), suppliers(name), gate_pass_items(name), gate_pass_vehicles(plate_no, is_crane)",
      { count: "exact" },
    )
    .order("bring_in_from", { ascending: false })
    .order("pass_seq", { ascending: false, nullsFirst: false })
    .range((page - 1) * PAGE, page * PAGE - 1);
  if (sp.cty) query = query.eq("company_id", sp.cty);
  if (sp.status) query = query.eq("status", sp.status);
  // "vào cổng hôm nay": CĐT đã đồng ý và hôm nay nằm trong khoảng ngày mang vào
  if (sp.hl === "1") query = query.eq("status", "approved").lte("bring_in_from", today).gte("bring_in_to", today);
  if (q) {
    // tìm theo số giấy, tên vật tư, biển số, tên lái xe hoặc CCCD
    const esc = q.replace(/[,()%]/g, " ");
    const [itm, veh] = await Promise.all([
      sb.from("gate_pass_items").select("pass_id").ilike("name", `%${esc}%`).limit(500),
      sb
        .from("gate_pass_vehicles")
        .select("pass_id")
        .or(`plate_no.ilike.%${esc}%,driver_name.ilike.%${esc}%,driver_id_number.ilike.%${esc}%`)
        .limit(500),
    ]);
    const ids = Array.from(new Set([...(itm.data ?? []), ...(veh.data ?? [])].map((x) => x.pass_id as string)));
    query = query.or(
      [`pass_no.ilike.%${esc}%`, ids.length ? `id.in.(${ids.join(",")})` : ""]
        .filter(Boolean)
        .join(","),
    );
  }
  const { data, error, count } = await query;
  const rows = (data ?? []) as unknown as Row[];
  const pages = Math.max(1, Math.ceil((count ?? 0) / PAGE));
  const qs = (patch: Record<string, string | number>) => {
    const u = new URLSearchParams(Object.entries(sp).filter(([, v]) => v) as [string, string][]);
    Object.entries(patch).forEach(([k, v]) => u.set(k, String(v)));
    return `?${u.toString()}`;
  };
  const activeFilters = ["cty", "status", "hl"].filter((k) => sp[k]).length + (q ? 1 : 0);

  if (!can(me, "gate.view")) return <NoAccess what="giấy vào cổng" />;
  return (
    <section className="flex flex-col gap-4">
      <ThuTucTabs />
      <PageHeader title="Giấy vào cổng">
        {can(me, "gate.write") && (
          <LinkButton href="/thu-tuc/giay-vao-cong/moi" primary icon="plus">
            Lập giấy
          </LinkButton>
        )}
      </PageHeader>

      <LiveSearchForm
        role="search"
        className="grid grid-cols-2 gap-2 rounded-xl border border-[var(--line)] bg-[var(--surface)] p-3 sm:grid-cols-4 lg:grid-cols-5"
      >
        <div className="relative col-span-2">
          <Icon
            name="search"
            className="pointer-events-none absolute top-1/2 left-3 size-4 -translate-y-1/2 text-[var(--muted)]"
          />
          <input
            name="q"
            type="search"
            defaultValue={q}
            placeholder="Tìm số giấy, vật tư, biển số, lái xe…"
            className={`${inputCls} pl-9`}
            aria-label="Tìm kiếm"
          />
        </div>
        {me?.seesAll && (
          <select name="cty" defaultValue={sp.cty ?? ""} className={inputCls} aria-label="Công ty">
            <option value="">Mọi công ty</option>
            {catalog.companies.map((c) => (
              <option key={c.id} value={c.id}>
                {c.name}
              </option>
            ))}
          </select>
        )}
        <select name="status" defaultValue={sp.status ?? ""} className={inputCls} aria-label="Trạng thái">
          <option value="">Mọi trạng thái</option>
          {Object.entries(vi.gatePassStatus).map(([k, v]) => (
            <option key={k} value={k}>
              {v}
            </option>
          ))}
        </select>
        <label className="flex min-h-10 items-center gap-2 text-sm">
          <input type="checkbox" name="hl" value="1" defaultChecked={sp.hl === "1"} className="size-4" />
          Vào cổng hôm nay
        </label>
        <div className="col-span-2 flex flex-wrap items-center gap-2 sm:col-span-4 lg:col-span-5">
          <Button type="submit" variant="primary" icon="filter">
            Lọc
          </Button>
          {activeFilters > 0 && (
            <Link href="/thu-tuc/giay-vao-cong" className={buttonCls("ghost")}>
              Xoá lọc ({activeFilters})
            </Link>
          )}
          <span className="num ml-auto text-sm text-[var(--muted)]" aria-live="polite">
            {formatNumber(count ?? 0)} giấy
          </span>
        </div>
      </LiveSearchForm>

      {error && <Alert>{vi.errors.UNKNOWN}</Alert>}
      {rows.length === 0 ? (
        <EmptyState
          action={
            activeFilters > 0 ? (
              <Link href="/thu-tuc/giay-vao-cong" className={buttonCls("ghost")}>
                Xoá bộ lọc
              </Link>
            ) : undefined
          }
        >
          {activeFilters > 0 ? "Không có giấy nào khớp bộ lọc." : "Chưa có giấy vào cổng nào."}
        </EmptyState>
      ) : (
        <RowList>
          {rows.map((r) => {
            const crane = r.gate_pass_vehicles.filter((v) => v.is_crane).length;
            return (
              <li key={r.id}>
                <Link href={`/thu-tuc/giay-vao-cong/${r.id}`} className={rowLinkCls}>
                  <div className="flex min-w-0 flex-col gap-0.5">
                    <p className="flex flex-wrap items-baseline gap-x-2">
                      <span className="num font-semibold">{r.pass_no}</span>
                      <span className="text-xs text-[var(--muted)]">
                        {r.companies?.name}
                        {r.suppliers ? ` · ${r.suppliers.name}` : ""}
                      </span>
                    </p>
                    <p className="truncate text-sm">{r.gate_pass_items.map((m) => m.name).join(", ") || "—"}</p>
                    <p className="num text-xs text-[var(--muted)]">
                      {formatDate(r.bring_in_from)}
                      {r.bring_in_to !== r.bring_in_from ? ` – ${formatDate(r.bring_in_to)}` : ""} ·{" "}
                      {r.gate_pass_vehicles.map((v) => v.plate_no).join(", ") || "chưa có xe"}
                      {crane ? ` · ${crane} xe cẩu` : ""}
                    </p>
                  </div>
                  <div className="flex shrink-0 items-center gap-2">
                    <StatusBadge status={gateStatusDot[r.status]} label={vi.gatePassStatus[r.status]} />
                    <Icon name="right" className="hidden size-4 text-[var(--muted)] sm:block" />
                  </div>
                </Link>
              </li>
            );
          })}
        </RowList>
      )}
      {pages > 1 && (
        <nav aria-label="Phân trang" className="flex items-center justify-center gap-2 text-sm">
          {page > 1 ? (
            <Link className={buttonCls("ghost")} href={qs({ page: page - 1 })}>
              <Icon name="left" /> Trước
            </Link>
          ) : (
            <span className={buttonCls("ghost", "opacity-40")} aria-hidden="true">
              <Icon name="left" /> Trước
            </span>
          )}
          <span className="num px-2 text-[var(--muted)]">
            Trang <b className="text-[var(--fg)]">{page}</b>/{pages}
          </span>
          {page < pages ? (
            <Link className={buttonCls("ghost")} href={qs({ page: page + 1 })}>
              Sau <Icon name="right" />
            </Link>
          ) : (
            <span className={buttonCls("ghost", "opacity-40")} aria-hidden="true">
              Sau <Icon name="right" />
            </span>
          )}
        </nav>
      )}
    </section>
  );
}
