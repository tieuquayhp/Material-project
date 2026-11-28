import Link from "next/link";
import { supabaseServer } from "@/lib/supabase/server";
import { vi } from "@/lib/i18n/vi";
import { Card } from "@/components/ui";

const STATUSES = ["draft", "in_review", "approved", "ordered", "delivered", "cancelled"] as const;

export default async function OverviewPage() {
  const sb = await supabaseServer();
  const [{ data: companies }, { data: rows }] = await Promise.all([
    sb.from("companies").select("id, name").order("code"),
    // chỉ lấy 2 cột nên tải hết phiếu trong phạm vi (< 5.000) là đủ nhanh
    sb.from("requests").select("company_id, status").limit(10000),
  ]);
  const count = new Map<string, number>();
  for (const r of rows ?? []) {
    for (const k of [`${r.company_id}|${r.status}`, `*|${r.status}`, `${r.company_id}|*`, "*|*"]) count.set(k, (count.get(k) ?? 0) + 1);
  }
  const visible = (companies ?? []).filter((c) => count.get(`${c.id}|*`));
  const n = (c: string, s: string) => count.get(`${c}|${s}`) ?? 0;

  return (
    <section className="flex flex-col gap-3">
      <h1 className="text-xl font-bold">Tổng quan</h1>
      <div className="grid grid-cols-2 gap-2 sm:grid-cols-3">
        {STATUSES.map((s) => (
          <Link key={s} href={`/phieu?status=${s}`}>
            <Card className="hover:border-[var(--accent)]">
              <p className="text-xs text-[var(--muted)]">{vi.status[s]}</p>
              <p className="text-2xl font-bold">{n("*", s)}</p>
            </Card>
          </Link>
        ))}
      </div>
      {visible.length > 0 && (
        <Card className="overflow-x-auto">
          <table className="w-full text-sm">
            <thead>
              <tr className="text-left text-xs text-[var(--muted)]">
                <th className="py-1 pr-2">Công ty</th>
                {STATUSES.map((s) => <th key={s} className="px-1 py-1 text-right">{vi.status[s]}</th>)}
                <th className="py-1 pl-1 text-right">Tổng</th>
              </tr>
            </thead>
            <tbody>
              {visible.map((c) => (
                <tr key={c.id} className="border-t border-[var(--line)]">
                  <td className="py-1 pr-2 font-semibold">{c.name}</td>
                  {STATUSES.map((s) => (
                    <td key={s} className="px-1 py-1 text-right">
                      <Link href={`/phieu?cty=${c.id}&status=${s}`}>{n(c.id, s) || "·"}</Link>
                    </td>
                  ))}
                  <td className="py-1 pl-1 text-right font-semibold">{n(c.id, "*")}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </Card>
      )}
      {(rows ?? []).length === 0 && <p className="text-[var(--muted)]">Chưa có phiếu nào.</p>}
    </section>
  );
}
