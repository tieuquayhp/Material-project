import Link from "next/link";
import { supabaseServer } from "@/lib/supabase/server";
import { formatDate } from "@/lib/format";
import { DOC_CFG, docDate, type DocKind, type DocRow } from "@/lib/docs";
import { DocTabs } from "@/components/doc-tabs";
import { can, getMe } from "@/lib/data";
import { canWriteDocs } from "@/lib/doc-access";
import { NoAccess } from "@/components/no-access";
import { Card, EmptyState, PageHeader, RowList, SectionTitle, rowLinkCls } from "@/components/ui";

export const metadata = { title: "Sổ văn bản" };

export default async function DocOverview() {
  const me = await getMe();
  if (!can(me, "docs.view") && !(await canWriteDocs())) return <NoAccess what="sổ văn bản" />;
  const sb = await supabaseServer();
  const now = new Date();
  const ym = `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, "0")}`;
  const load = async (k: DocKind) => {
    const c = DOC_CFG[k];
    const { data } = await sb.from(c.table).select("id, no, code, content, received_date, issuer, issued_date, recipients").order(c.dateCol, { ascending: false }).order("no", { ascending: false }).limit(5000);
    return (data ?? []) as unknown as DocRow[];
  };
  const [den, di] = await Promise.all([load("den"), load("di")]);
  const inMonth = (rows: DocRow[], k: DocKind) => rows.filter((r) => docDate(r, k).startsWith(ym)).length;
  const kpis: [string, number][] = [
    ["Văn bản đến (tổng)", den.length],
    ["Văn bản đi (tổng)", di.length],
    [`Đến trong tháng ${ym.slice(5)}/${ym.slice(0, 4)}`, inMonth(den, "den")],
    [`Đi trong tháng ${ym.slice(5)}/${ym.slice(0, 4)}`, inMonth(di, "di")],
  ];
  const recent = (k: DocKind, rows: DocRow[]) => (
    <Card>
      <SectionTitle aside={<Link href={`/van-ban/${k}`} className="text-sm font-semibold text-[var(--link)]">Xem tất cả</Link>}>
        {DOC_CFG[k].label} gần đây
      </SectionTitle>
      {rows.length === 0 ? (
        <EmptyState>Chưa có văn bản nào.</EmptyState>
      ) : (
        <RowList>
          {rows.slice(0, 6).map((r) => (
            <li key={r.id}>
              <Link href={`/van-ban/${k}/${r.id}`} className={rowLinkCls}>
                <div className="flex min-w-0 flex-col gap-0.5">
                  <p className="line-clamp-2 text-sm">{r.content}</p>
                  <p className="num text-xs text-[var(--muted)]">Số {r.no} · {formatDate(docDate(r, k))}</p>
                </div>
              </Link>
            </li>
          ))}
        </RowList>
      )}
    </Card>
  );
  return (
    <section className="flex flex-col gap-4">
      <DocTabs />
      <PageHeader title="Sổ văn bản đến – đi" />
      <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
        {kpis.map(([l, n]) => (
          <div key={l} className="rounded-xl border border-[var(--line)] bg-[var(--surface)] p-4">
            <div className="num text-3xl font-bold text-[var(--accent)]">{n}</div>
            <div className="text-sm text-[var(--muted)]">{l}</div>
          </div>
        ))}
      </div>
      <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
        {recent("den", den)}
        {recent("di", di)}
      </div>
    </section>
  );
}
