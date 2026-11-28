import Link from "next/link";
import { supabaseServer } from "@/lib/supabase/server";
import { vi } from "@/lib/i18n/vi";
import { formatNumber } from "@/lib/format";
import { Icon } from "@/components/icons";
import { Card, EmptyState, PageHeader, statusDot } from "@/components/ui";

const STATUSES = ["draft", "in_review", "approved", "ordered", "delivered", "cancelled"] as const;

export default async function OverviewPage() {
  const sb = await supabaseServer();
  const [{ data: companies }, { data: rows }] = await Promise.all([
    sb.from("companies").select("id, name").order("code"),
    // chỉ lấy 2 cột nên tải hết phiếu trong phạm vi (< 5.000) là đủ nhanh
    sb.from("requests").select("company_id, status").limit(10000),
  ]);
  const { count: withPdn } = await sb
    .from("request_pdn_files")
    .select("request_id", { count: "exact", head: true });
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
      {total > 0 && (
        <Link
          href="/phieu?pdn=chua"
          className="flex items-center justify-between gap-3 rounded-xl border border-[var(--line)] bg-[var(--surface)] px-4 py-3 text-sm transition-colors hover:border-[var(--accent)]"
        >
          <span className="flex items-center gap-2">
            <Icon name="clip" className="text-[var(--muted)]" />
            Phiếu chưa có file phiếu đề nghị
          </span>
          <span className="num font-bold">
            {formatNumber(Math.max(0, total - (withPdn ?? 0)))}{" "}
            <span className="font-normal text-[var(--muted)]">/ {formatNumber(total)}</span>
          </span>
        </Link>
      )}
      {visible.length > 0 && (
        <Card flush>
          <div className="border-b border-[var(--line)] px-4 py-3">
            <h2 className="text-base font-semibold">Theo công ty</h2>
          </div>
          <div className="overflow-x-auto">
            <table className="num w-full min-w-[640px] text-sm">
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
                      {c.name}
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
    </section>
  );
}
