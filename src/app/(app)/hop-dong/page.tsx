import Link from "next/link";
import { supabaseServer } from "@/lib/supabase/server";
import { can, getMe } from "@/lib/data";
import { NoAccess } from "@/components/no-access";
import { formatDate, formatNumber } from "@/lib/format";
import { CONTRACT_SELECT, KIND_LABEL, STATUS_LABEL, type ContractRow, type ContractStatus } from "@/lib/contracts";
import { Icon } from "@/components/icons";
import { RequestTabs } from "@/components/request-tabs";
import { Alert, Button, EmptyState, LinkButton, PageHeader, RowList, StatusBadge, buttonCls, cx, inputCls, rowLinkCls } from "@/components/ui";
import { LiveSearchForm } from "@/components/live-search-form";

export const metadata = { title: "Hợp đồng NCC" };
type SP = Promise<Record<string, string | undefined>>;
const fold = (s: string) => s.normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/[đĐ]/g, "d").toLowerCase();

export default async function ContractsPage({ searchParams }: { searchParams: SP }) {
  const sp = await searchParams;
  const q = (sp.q ?? "").trim();
  const ncc = sp.ncc ?? "";
  const tt = sp.tt ?? "";
  const [me, sb] = await Promise.all([getMe(), supabaseServer()]);
  if (!can(me, "contracts.view")) return <NoAccess what="hợp đồng nhà cung cấp" />;
  const { data, error } = await sb.from("supplier_contracts_v").select(CONTRACT_SELECT).order("signed_date", { ascending: false, nullsFirst: false }).limit(5000);
  const all = (data ?? []) as unknown as ContractRow[];
  const count: Record<string, number> = { all: all.length, active: 0, expiring: 0, expired: 0, not_started: 0, cancelled: 0 };
  all.forEach((c) => count[c.status]++);
  const suppliers = Array.from(new Map(all.map((c) => [c.supplier_id, c.supplier_name ?? ""])).entries()).sort((a, b) =>
    a[1].localeCompare(b[1], "vi"),
  );
  const fq = fold(q);
  const rows = all.filter(
    (c) =>
      (!ncc || c.supplier_id === ncc) &&
      (!tt || c.status === tt) &&
      (!fq || fold([c.contract_no, c.supplier_name, c.parent_no, c.note].join(" ")).includes(fq)),
  );
  const qs = (patch: Record<string, string>) => {
    const u = new URLSearchParams(Object.entries(sp).filter(([, v]) => v) as [string, string][]);
    Object.entries(patch).forEach(([k, v]) => (v === "" ? u.delete(k) : u.set(k, v)));
    return `?${u.toString()}`;
  };
  const filtered = !!(q || ncc || tt);
  const chips: [string, string][] = [["", "Tất cả"], ...(Object.entries(STATUS_LABEL) as [ContractStatus, string][])];

  return (
    <section className="flex flex-col gap-4">
      <RequestTabs />
      <PageHeader title="Hợp đồng nhà cung cấp">
        {can(me, "contracts.write") && (
          <LinkButton href="/hop-dong/moi" icon="plus" primary>
            Thêm hợp đồng
          </LinkButton>
        )}
      </PageHeader>

      <LiveSearchForm role="search" className="grid grid-cols-1 gap-2 rounded-xl border border-[var(--line)] bg-[var(--surface)] p-3 sm:grid-cols-[1fr_minmax(0,18rem)_auto]">
        {tt && <input type="hidden" name="tt" value={tt} />}
        <div className="relative">
          <Icon name="search" className="pointer-events-none absolute top-1/2 left-3 size-4 -translate-y-1/2 text-[var(--muted)]" />
          <input name="q" type="search" defaultValue={q} placeholder="Tìm số hợp đồng, NCC, ghi chú…" className={`${inputCls} pl-9`} aria-label="Tìm hợp đồng" />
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
            <Link href="/hop-dong" className={buttonCls("ghost")}>
              Xoá lọc
            </Link>
          )}
        </div>
      </LiveSearchForm>
      <nav aria-label="Lọc theo trạng thái" className="flex flex-wrap gap-2">
        {chips.map(([k, label]) => (
          <Link
            key={k || "all"}
            href={qs({ tt: k })}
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

      {error && <Alert>Không tải được danh sách hợp đồng.</Alert>}
      {rows.length === 0 ? (
        <EmptyState>{filtered ? "Không có hợp đồng nào khớp bộ lọc." : "Chưa có hợp đồng. Bấm “Thêm hợp đồng” hoặc tạo từ ncc_info khi nạp tracking."}</EmptyState>
      ) : (
        <RowList>
          {rows.map((c) => (
            <li key={c.id}>
              <Link href={`/hop-dong/${c.id}`} className={rowLinkCls}>
                <div className="flex min-w-0 flex-1 flex-col gap-0.5">
                  <p className="flex flex-wrap items-baseline gap-x-2">
                    <span className="num font-semibold">{c.contract_no}</span>
                    <span className="truncate text-sm">{c.supplier_name}</span>
                  </p>
                  <p className="num text-xs text-[var(--muted)]">
                    {KIND_LABEL[c.kind]}
                    {c.parent_no ? ` của ${c.parent_no}` : ""}
                    {c.signed_date ? ` · ký ${formatDate(c.signed_date)}` : ""}
                    {c.valid_to ? ` · hiệu lực đến ${formatDate(c.valid_to)}` : ""}
                  </p>
                </div>
                <div className="flex shrink-0 items-center gap-2">
                  <StatusBadge status={c.status} label={STATUS_LABEL[c.status]} />
                  <Icon name="right" className="hidden size-4 text-[var(--muted)] sm:block" />
                </div>
              </Link>
            </li>
          ))}
        </RowList>
      )}
    </section>
  );
}
