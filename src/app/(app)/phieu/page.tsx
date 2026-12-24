import Link from "next/link";
import { supabaseServer } from "@/lib/supabase/server";
import { can, getFilterLists, getMe } from "@/lib/data";
import { NoAccess } from "@/components/no-access";
import { formatDate, formatNumber } from "@/lib/format";
import { vi } from "@/lib/i18n/vi";
import { Icon } from "@/components/icons";
import { RequestTabs } from "@/components/request-tabs";
import { MobileFilters } from "@/components/mobile-filters";
import { LiveSearchForm } from "@/components/live-search-form";
import { QuickRequestDialog } from "@/components/quick-request-dialog";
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
  request_no: string | null;
  request_date: string;
  status: keyof typeof vi.status;
  form_type: keyof typeof vi.formType;
  companies: { name: string; code: string } | null;
  work_items: { name: string } | null;
  expected_date: string | null;
  delivered_date: string | null;
  request_lines: { name: string }[];
};
type SP = Promise<Record<string, string | undefined>>;

const PAGE = 50;

export default async function RequestsPage({ searchParams }: { searchParams: SP }) {
  const sp = await searchParams;
  const [me, catalog, sb] = await Promise.all([getMe(), getFilterLists(), supabaseServer()]);
  const q = (sp.q ?? "").trim();
  const page = Math.max(1, Number(sp.page ?? 1));

  // lọc có/chưa có file PĐN bằng nhúng bảng attachments (inner = có, left + is null = chưa)
  const pdnEmbed = sp.pdn === "co" ? ", pdn:attachments!inner(id)" : sp.pdn === "chua" ? ", pdn:attachments(id)" : "";
  let query = sb
    .from("requests")
    .select(
      `id, request_no, request_date, status, form_type, expected_date, delivered_date, companies(name, code), work_items(name), request_lines(name)${pdnEmbed}`,
      { count: "exact" },
    )
    .order("request_date", { ascending: false })
    .order("request_no_seq", { ascending: false })
    .range((page - 1) * PAGE, page * PAGE - 1);
  if (sp.cty) query = query.eq("company_id", sp.cty);
  if (sp.status) query = query.eq("status", sp.status);
  if (sp.loai) query = query.eq("form_type", sp.loai);
  if (sp.hm) query = query.eq("work_item_id", sp.hm);
  if (sp.thang) {
    const [y, m] = sp.thang.split("-").map(Number);
    const end = new Date(Date.UTC(y, m, 1)).toISOString().slice(0, 10);
    query = query.gte("request_date", `${sp.thang}-01`).lt("request_date", end);
  }
  if (pdnEmbed) query = query.eq("pdn.slot", "pdn").is("pdn.removed_at", null);
  if (sp.pdn === "chua") query = query.is("pdn", null);
  if (q) {
    // tìm theo số phiếu, ghi chú hoặc tên vật tư trong dòng
    const { data: hits } = await sb
      .from("request_lines")
      .select("request_id")
      .ilike("name", `%${q}%`)
      .limit(500);
    const ids = Array.from(new Set((hits ?? []).map((h) => h.request_id)));
    const esc = q.replace(/[,()]/g, " ");
    query = query.or(
      [
        `request_no.ilike.%${esc}%`,
        `legacy_no.ilike.%${esc}%`,
        `note.ilike.%${esc}%`,
        ids.length ? `id.in.(${ids.join(",")})` : "",
      ]
        .filter(Boolean)
        .join(","),
    );
  }
  const { data, error, count } = await query;
  const rows = (data ?? []) as unknown as Row[];
  // số file phiếu đề nghị (biểu tượng kẹp giấy) — chỉ lấy cho các phiếu đang hiển thị
  const { data: pdnRows } = rows.length
    ? await sb.from("request_pdn_files").select("request_id, n").in("request_id", rows.map((r) => r.id))
    : { data: [] };
  const pdnCount = new Map((pdnRows ?? []).map((x) => [x.request_id as string, x.n as number]));
  const pages = Math.max(1, Math.ceil((count ?? 0) / PAGE));
  const qs = (patch: Record<string, string | number>) => {
    const u = new URLSearchParams(Object.entries(sp).filter(([, v]) => v) as [string, string][]);
    Object.entries(patch).forEach(([k, v]) => u.set(k, String(v)));
    return `?${u.toString()}`;
  };

  // xuất Excel theo đúng bộ lọc đang chọn (bỏ phân trang)
  const exportQs = (() => {
    const u = new URLSearchParams(Object.entries(sp).filter(([k, v]) => v && k !== "page") as [string, string][]);
    return u.toString() ? `?${u.toString()}` : "";
  })();
  const activeFilters =
    ["cty", "status", "loai", "hm", "thang", "pdn"].filter((k) => sp[k]).length + (q ? 1 : 0);

  if (!can(me, "requests.view")) return <NoAccess what="phiếu đề nghị" />;
  return (
    <section className="flex flex-col gap-4">
      <RequestTabs />
      <PageHeader title="Phiếu đề nghị">
        <a href={`/api/phieu/xlsx${exportQs}`} className={buttonCls("ghost")}>
          <Icon name="download" /> Xuất Excel
        </a>
        {can(me, "requests.write") && (
          <QuickRequestDialog
            companies={catalog.companies.map((c) => ({ id: c.id, name: c.name }))}
            workItems={catalog.workItems.map((w) => ({ id: w.id, name: w.name }))}
          />
        )}
        {can(me, "requests.write") && (
          <LinkButton href="/phieu/moi" primary icon="plus">
            Lập phiếu
          </LinkButton>
        )}
      </PageHeader>

      <LiveSearchForm
        role="search"
        className="grid grid-cols-2 gap-2 rounded-xl border border-[var(--line)] bg-[var(--surface)] p-3 sm:grid-cols-4 lg:grid-cols-7"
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
            placeholder="Tìm số phiếu, vật tư, ghi chú…"
            className={`${inputCls} pl-9`}
            aria-label="Tìm kiếm"
          />
        </div>
        <MobileFilters active={activeFilters - (q ? 1 : 0)} buttonClassName="col-span-2">
          {me?.seesAll && (
            <select name="cty" defaultValue={sp.cty ?? ""} className={`${inputCls} col-span-2 sm:col-span-1`} aria-label="Công ty">
              <option value="">Mọi công ty</option>
              {catalog.companies.map((c) => (
                <option key={c.id} value={c.id}>
                  {c.name}
                </option>
              ))}
            </select>
          )}
          <select
            name="status"
            defaultValue={sp.status ?? ""}
            className={`${inputCls} col-span-2 sm:col-span-1`}
            aria-label="Trạng thái"
          >
            <option value="">Mọi trạng thái</option>
            {Object.entries(vi.status)
              .filter(([k]) => k !== "returned")
              .map(([k, v]) => (
                <option key={k} value={k}>
                  {v}
                </option>
              ))}
          </select>
          <select name="hm" defaultValue={sp.hm ?? ""} className={`${inputCls} col-span-2 sm:col-span-1`} aria-label="Hạng mục">
            <option value="">Mọi hạng mục</option>
            {catalog.workItems.map((w) => (
              <option key={w.id} value={w.id}>
                {w.name}
              </option>
            ))}
          </select>
          <label className="col-span-2 flex items-center gap-2 text-sm text-[var(--muted)] sm:col-span-1">
            <span className="shrink-0">Tháng</span>
            <input type="month" name="thang" defaultValue={sp.thang ?? ""} className={inputCls} />
          </label>
          <select
            name="pdn"
            defaultValue={sp.pdn ?? ""}
            className={`${inputCls} col-span-2 sm:col-span-1`}
            aria-label="File phiếu đề nghị"
          >
            <option value="">File PĐN: tất cả</option>
            <option value="co">Đã có file PĐN</option>
            <option value="chua">Chưa có file PĐN</option>
          </select>
        </MobileFilters>
        <div className="col-span-2 flex flex-wrap items-center gap-2 sm:col-span-4 lg:col-span-7">
          <Button type="submit" variant="primary" icon="filter">
            Lọc
          </Button>
          {activeFilters > 0 && (
            <Link href="/phieu" className={buttonCls("ghost")}>
              Xoá lọc ({activeFilters})
            </Link>
          )}
          <span className="num ml-auto text-sm text-[var(--muted)]" aria-live="polite">
            {formatNumber(count ?? 0)} phiếu
          </span>
        </div>
      </LiveSearchForm>

      {error && <Alert>{vi.errors.UNKNOWN}</Alert>}
      {rows.length === 0 ? (
        <EmptyState
          action={
            activeFilters > 0 ? (
              <Link href="/phieu" className={buttonCls("ghost")}>
                Xoá bộ lọc
              </Link>
            ) : undefined
          }
        >
          {activeFilters > 0 ? "Không có phiếu nào khớp bộ lọc." : "Chưa có phiếu nào."}
        </EmptyState>
      ) : (
        <RowList>
          {rows.map((r) => (
            <li key={r.id}>
              <Link href={`/phieu/${r.id}`} className={rowLinkCls}>
                <div className="flex min-w-0 flex-col gap-0.5">
                  <p className="flex flex-wrap items-baseline gap-x-2">
                    <span className="num font-semibold">{r.request_no ?? "chưa có số"}</span>
                    <span className="text-xs text-[var(--muted)]">
                      <span className="sm:hidden">{r.companies?.code}</span>
                      <span className="hidden sm:inline">{r.companies?.name}</span> ·{" "}
                      {vi.formType[r.form_type]}
                    </span>
                  </p>
                  <p className="truncate text-sm">
                    {r.request_lines.map((l) => l.name).join(", ") || "—"}
                  </p>
                  <p className="num text-xs text-[var(--muted)]">
                    {formatDate(r.request_date)}
                    {r.work_items ? ` · ${r.work_items.name}` : ""}
                    {r.expected_date ? ` · Dự kiến ${formatDate(r.expected_date)}` : ""}
                    {r.delivered_date ? ` · Giao ${formatDate(r.delivered_date)}` : ""}
                  </p>
                </div>
                <div className="flex shrink-0 items-center gap-2">
                  {pdnCount.get(r.id) ? (
                    <span
                      className="num inline-flex items-center gap-0.5 text-xs text-[var(--muted)]"
                      title={`${pdnCount.get(r.id)} file phiếu đề nghị`}
                    >
                      <Icon name="clip" className="size-3.5" />
                      {pdnCount.get(r.id)}
                      <span className="sr-only"> file phiếu đề nghị</span>
                    </span>
                  ) : null}
                  <StatusBadge status={r.status} label={vi.status[r.status]} />
                  <Icon name="right" className="hidden size-4 text-[var(--muted)] sm:block" />
                </div>
              </Link>
            </li>
          ))}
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
