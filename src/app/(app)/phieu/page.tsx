import { supabaseServer } from "@/lib/supabase/server";
import { formatDate } from "@/lib/format";
import { vi } from "@/lib/i18n/vi";

type Row = { id: string; request_no: string; request_date: string; status: keyof typeof vi.status; form_type: keyof typeof vi.formType };

// Danh sách phiếu (bản đầu: chưa có bộ lọc — task T025)
export default async function RequestsPage() {
  const supabase = await supabaseServer();
  const { data, error } = await supabase
    .from("requests")
    .select("id, request_no, request_date, status, form_type")
    .order("request_date", { ascending: false })
    .limit(50);
  if (error) return <p role="alert" className="text-red-600">{vi.errors.UNKNOWN}</p>;
  const rows = (data ?? []) as Row[];
  return (
    <section className="flex flex-col gap-2">
      <h1 className="text-xl font-bold">Phiếu đề nghị</h1>
      {rows.length === 0 ? (
        <p className="rounded-xl border border-dashed border-[var(--line)] p-6 text-center text-[var(--muted)]">Chưa có phiếu nào.</p>
      ) : (
        <ul className="divide-y divide-[var(--line)] overflow-hidden rounded-xl border border-[var(--line)] bg-[var(--surface)]">
          {rows.map((r) => (
            <li key={r.id} className="flex items-center justify-between gap-3 px-4 py-3">
              <div className="min-w-0">
                <p className="font-semibold">{r.request_no}</p>
                <p className="text-xs text-[var(--muted)]">
                  {formatDate(r.request_date)} · {vi.formType[r.form_type]}
                </p>
              </div>
              <span className="rounded-full bg-[var(--bg)] px-3 py-1 text-xs font-semibold">{vi.status[r.status]}</span>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}
