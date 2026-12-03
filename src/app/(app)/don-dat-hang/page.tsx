import Link from "next/link";
import { supabaseServer } from "@/lib/supabase/server";
import { can, getMe } from "@/lib/data";
import { NoAccess } from "@/components/no-access";
import { formatDate, formatNumber } from "@/lib/format";
import { PO_SELECT, type PoRow } from "@/lib/po-data";
import { Icon } from "@/components/icons";
import { RequestTabs } from "@/components/request-tabs";
import { PoStatusBadge } from "@/components/po-status";
import { LiveSearchForm } from "@/components/live-search-form";
import {
  Alert,
  Button,
  EmptyState,
  LinkButton,
  PageHeader,
  RowList,
  buttonCls,
  cx,
  inputCls,
  rowLinkCls,
} from "@/components/ui";

export const metadata = { title: "Đơn đặt hàng" };
type SP = Promise<Record<string, string | undefined>>;
const PAGE = 50;
const fold = (s: string) =>
  s.normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/[đĐ]/g, "d").toLowerCase();

export default async function PurchaseOrdersPage({ searchParams }: { searchParams: SP }) {
  const sp = await searchParams;
  const q = (sp.q ?? "").trim();
  const ncc = sp.ncc ?? "";
  const tt = sp.tt ?? "";
  const page = Math.max(1, Number(sp.page ?? 1));
  const [me, sb] = await Promise.all([getMe(), supabaseServer()]);
  const { data, error } = await sb
    .from("purchase_orders")
    .select(PO_SELECT)
    .order("order_date", { ascending: false })
    .order("po_no", { ascending: false })
    .limit(5000);
  const all = (data ?? []) as unknown as PoRow[];
  const active = all.filter((o) => o.status !== "cancelled");
  const count = { all: all.length, open: 0, received: 0, cancelled: 0 } as Record<string, number>;
  all.forEach((o) => count[o.status]++);
  const suppliers = Array.from(
    new Map(all.map((o) => [o.supplier_id, o.suppliers?.name ?? ""])).entries(),
  ).sort((a, b) => a[1].localeCompare(b[1], "vi"));

  const fq = fold(q);
  const rows = all.filter(
    (o) =>
      (!ncc || o.supplier_id === ncc) &&
      (!tt || o.status === tt) &&
      (!fq ||
        fold(
          [
            o.po_no,
            o.suppliers?.name,
            o.requests?.request_no,
            o.note,
            ...o.purchase_order_lines.map((l) => l.name),
          ].join(" "),
        ).includes(fq)),
  );
  const pages = Math.max(1, Math.ceil(rows.length / PAGE));
  const shown = rows.slice((page - 1) * PAGE, page * PAGE);
  const qs = (patch: Record<string, string | number>) => {
    const u = new URLSearchParams(Object.entries(sp).filter(([, v]) => v) as [string, string][]);
    Object.entries(patch).forEach(([k, v]) => (v === "" ? u.delete(k) : u.set(k, String(v))));
    return `?${u.toString()}`;
  };
  const filtered = !!(q || ncc || tt);
  const chips: [string, string][] = [
    ["", "Tất cả"],
    ["open", "Chưa nhận đủ"],
    ["received", "Đã nhận đủ"],
    ["cancelled", "Đã huỷ"],
  ];

  if (!can(me, "po.view")) return <NoAccess what="đơn đặt hàng" />;
  return (
    <section className="flex flex-col gap-4">
      <RequestTabs />
      <PageHeader title="Đơn đặt hàng">
        {can(me, "po.write") && (
          <LinkButton href="/don-dat-hang/moi" icon="plus" primary>
            Lập đơn
          </LinkButton>
        )}
      </PageHeader>

      <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
        {[
          ["Số đơn", active.length],
          ["Dòng vật tư đặt", active.reduce((a, o) => a + o.purchase_order_lines.length, 0)],
          ["Chưa nhận đủ", count.open],
          ["Đã nhận đủ", count.received],
        ].map(([k, v]) => (
          <div
            key={k}
            className="flex flex-col gap-1 rounded-xl border border-[var(--line)] bg-[var(--surface)] p-4"
          >
            <span className="text-xs font-semibold text-[var(--muted)]">{k}</span>
            <span className="num text-2xl font-bold tracking-tight">
              {formatNumber(v as number)}
            </span>
          </div>
        ))}
      </div>

      <LiveSearchForm
        role="search"
        className="grid grid-cols-1 gap-2 rounded-xl border border-[var(--line)] bg-[var(--surface)] p-3 sm:grid-cols-[1fr_minmax(0,18rem)_auto]"
      >
        {tt && <input type="hidden" name="tt" value={tt} />}
        <div className="relative">
          <Icon
            name="search"
            className="pointer-events-none absolute top-1/2 left-3 size-4 -translate-y-1/2 text-[var(--muted)]"
          />
          <input
            name="q"
            type="search"
            defaultValue={q}
            placeholder="Tìm số đơn, NCC, phiếu đề nghị, vật tư…"
            className={`${inputCls} pl-9`}
            aria-label="Tìm đơn đặt hàng"
          />
        </div>
        <select name="ncc" defaultValue={ncc} className={inputCls} aria-label="Nhà cung cấp">
          <option value="">Mọi nhà cung cấp</option>
          {suppliers.map(([id, name]) => (
            <option key={id} value={id}>
              {name}
            </option>
          ))}
        </select>
        <div className="flex items-center gap-2">
          <Button type="submit" variant="primary" icon="filter">
            Lọc
          </Button>
          {filtered && (
            <Link href="/don-dat-hang" className={buttonCls("ghost")}>
              Xoá lọc
            </Link>
          )}
        </div>
      </LiveSearchForm>
      <nav aria-label="Lọc theo trạng thái" className="flex flex-wrap gap-2">
        {chips.map(([k, label]) => (
          <Link
            key={k || "all"}
            href={qs({ tt: k, page: 1 })}
            aria-current={tt === k ? "true" : undefined}
            className={cx(
              "num inline-flex min-h-9 items-center gap-1.5 rounded-full border px-3 text-sm font-semibold transition-colors",
              tt === k
                ? "border-[var(--accent)] bg-[var(--accent)] text-[var(--on-accent)]"
                : "border-[var(--line)] bg-[var(--surface)] text-[var(--muted)] hover:text-[var(--fg)]",
            )}
          >
            {label}
            <span className="opacity-70">{formatNumber(count[k || "all"])}</span>
          </Link>
        ))}
      </nav>

      {error && <Alert>Không tải được danh sách đơn đặt hàng.</Alert>}
      {shown.length === 0 ? (
        <EmptyState
          action={
            filtered ? (
              <Link href="/don-dat-hang" className={buttonCls("ghost")}>
                Xoá bộ lọc
              </Link>
            ) : undefined
          }
        >
          {filtered
            ? "Không có đơn nào khớp bộ lọc."
            : "Chưa có đơn đặt hàng. Mở một phiếu đã duyệt và bấm “Đặt hàng”."}
        </EmptyState>
      ) : (
        <RowList>
          {shown.map((o) => {
            const tot = o.purchase_order_lines.reduce((a, l) => a + Number(l.qty_ordered), 0);
            const got = o.purchase_order_lines.reduce(
              (a, l) => a + Math.min(Number(l.qty_received), Number(l.qty_ordered)),
              0,
            );
            const pct = tot ? Math.round((got / tot) * 100) : 0;
            return (
              <li key={o.id}>
                <Link href={`/don-dat-hang/${o.id}`} className={rowLinkCls}>
                  <div className="flex min-w-0 flex-1 flex-col gap-0.5">
                    <p className="flex flex-wrap items-baseline gap-x-2">
                      <span className="num font-semibold">{o.po_no}</span>
                      <span className="truncate text-sm">{o.suppliers?.name}</span>
                    </p>
                    <p className="truncate text-sm text-[var(--muted)]">
                      {o.purchase_order_lines.map((l) => l.name).join(", ")}
                    </p>
                    <p className="num text-xs text-[var(--muted)]">
                      Đặt {formatDate(o.order_date)}
                      {o.expected_date ? ` · giao ${formatDate(o.expected_date)}` : ""}
                      {o.requests ? ` · PĐN ${o.requests.request_no ?? "chưa có số"}` : ""}
                      {o.status !== "cancelled" ? ` · đã nhận ${pct}%` : ""}
                    </p>
                  </div>
                  <div className="flex shrink-0 items-center gap-2">
                    <PoStatusBadge status={o.status} />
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
          {page > 1 && (
            <Link className={buttonCls("ghost")} href={qs({ page: page - 1 })}>
              <Icon name="left" /> Trước
            </Link>
          )}
          <span className="num px-2 text-[var(--muted)]">
            Trang <b className="text-[var(--fg)]">{page}</b>/{pages}
          </span>
          {page < pages && (
            <Link className={buttonCls("ghost")} href={qs({ page: page + 1 })}>
              Sau <Icon name="right" />
            </Link>
          )}
        </nav>
      )}
    </section>
  );
}
