import Link from "next/link";
import { supabaseServer } from "@/lib/supabase/server";
import { formatDate } from "@/lib/format";
import { vi } from "@/lib/i18n/vi";
import { Alert } from "@/components/ui";

type Row = { id: string; request_no: string; request_date: string; form_type: keyof typeof vi.formType; company_id: string; current_step_order: number };

export default async function PendingPage() {
  const sb = await supabaseServer();
  const { data, error } = await sb.rpc("my_pending_requests");
  const rows = (data ?? []) as Row[];
  const { data: companies } = await sb.from("companies").select("id, name");
  const cname = new Map((companies ?? []).map((c) => [c.id, c.name]));

  return (
    <section className="flex flex-col gap-3">
      <h1 className="text-xl font-bold">Chờ tôi duyệt</h1>
      {error && <Alert>{vi.errors.UNKNOWN}</Alert>}
      {rows.length === 0 ? (
        <p className="rounded-xl border border-dashed border-[var(--line)] p-6 text-center text-[var(--muted)]">Không có phiếu nào đang chờ bạn duyệt.</p>
      ) : (
        <ul className="divide-y divide-[var(--line)] overflow-hidden rounded-xl border border-[var(--line)] bg-[var(--surface)]">
          {rows.map((r) => (
            <li key={r.id}>
              <Link href={`/phieu/${r.id}`} className="flex items-center justify-between gap-3 px-4 py-3 hover:bg-[var(--bg)]">
                <div className="min-w-0">
                  <p className="font-semibold">{r.request_no} <span className="text-xs font-normal text-[var(--muted)]">· {cname.get(r.company_id)} · {vi.formType[r.form_type]}</span></p>
                  <p className="text-xs text-[var(--muted)]">{formatDate(r.request_date)} · bước {r.current_step_order}</p>
                </div>
                <span className="text-sm font-semibold text-[var(--accent)]">Mở ›</span>
              </Link>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}
