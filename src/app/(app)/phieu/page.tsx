import Link from "next/link";
import { supabaseServer } from "@/lib/supabase/server";
import { can, getCatalog, getMe } from "@/lib/data";
import { formatDate } from "@/lib/format";
import { vi } from "@/lib/i18n/vi";
import { Alert, LinkButton, StatusBadge, inputCls } from "@/components/ui";

type Row = {
  id: string; request_no: string; request_date: string; status: keyof typeof vi.status; form_type: keyof typeof vi.formType;
  companies: { name: string } | null; work_items: { name: string } | null; request_lines: { name: string }[];
};
type SP = Promise<Record<string, string | undefined>>;

const PAGE = 50;

export default async function RequestsPage({ searchParams }: { searchParams: SP }) {
  const sp = await searchParams;
  const [me, catalog, sb] = await Promise.all([getMe(), getCatalog(), supabaseServer()]);
  const q = (sp.q ?? "").trim();
  const page = Math.max(1, Number(sp.page ?? 1));

  let query = sb
    .from("requests")
    .select("id, request_no, request_date, status, form_type, companies(name), work_items(name), request_lines(name)", { count: "exact" })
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
  if (q) {
    // tìm theo số phiếu, ghi chú hoặc tên vật tư trong dòng
    const { data: hits } = await sb.from("request_lines").select("request_id").ilike("name", `%${q}%`).limit(500);
    const ids = Array.from(new Set((hits ?? []).map((h) => h.request_id)));
    const esc = q.replace(/[,()]/g, " ");
    query = query.or([`request_no.ilike.%${esc}%`, `legacy_no.ilike.%${esc}%`, `note.ilike.%${esc}%`, ids.length ? `id.in.(${ids.join(",")})` : ""].filter(Boolean).join(","));
  }
  const { data, error, count } = await query;
  const rows = (data ?? []) as unknown as Row[];
  const pages = Math.max(1, Math.ceil((count ?? 0) / PAGE));
  const qs = (patch: Record<string, string | number>) => {
    const u = new URLSearchParams(Object.entries(sp).filter(([, v]) => v) as [string, string][]);
    Object.entries(patch).forEach(([k, v]) => u.set(k, String(v)));
    return `?${u.toString()}`;
  };

  return (
    <section className="flex flex-col gap-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h1 className="text-xl font-bold">Phiếu đề nghị</h1>
        {can(me, "requester") && <LinkButton href="/phieu/moi" primary>+ Lập phiếu</LinkButton>}
      </div>

      <form className="grid grid-cols-2 gap-2 sm:grid-cols-6">
        <input name="q" defaultValue={q} placeholder="Tìm số phiếu, vật tư…" className={`${inputCls} col-span-2`} aria-label="Tìm kiếm" />
        {me?.seesAll && (
          <select name="cty" defaultValue={sp.cty ?? ""} className={inputCls} aria-label="Công ty">
            <option value="">Mọi công ty</option>
            {catalog.companies.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
          </select>
        )}
        <select name="status" defaultValue={sp.status ?? ""} className={inputCls} aria-label="Trạng thái">
          <option value="">Mọi trạng thái</option>
          {Object.entries(vi.status).filter(([k]) => k !== "returned").map(([k, v]) => <option key={k} value={k}>{v}</option>)}
        </select>
        <select name="hm" defaultValue={sp.hm ?? ""} className={inputCls} aria-label="Hạng mục">
          <option value="">Mọi hạng mục</option>
          {catalog.workItems.map((w) => <option key={w.id} value={w.id}>{w.name}</option>)}
        </select>
        <input type="month" name="thang" defaultValue={sp.thang ?? ""} className={inputCls} aria-label="Tháng" />
        <div className="col-span-2 flex gap-2 sm:col-span-6">
          <button className="rounded-lg bg-[var(--accent)] px-4 py-2 text-sm font-semibold text-white">Lọc</button>
          <Link href="/phieu" className="rounded-lg border border-[var(--line)] px-4 py-2 text-sm font-semibold">Xoá lọc</Link>
          <span className="ml-auto self-center text-xs text-[var(--muted)]">{count ?? 0} phiếu</span>
        </div>
      </form>

      {error && <Alert>{vi.errors.UNKNOWN}</Alert>}
      {rows.length === 0 ? (
        <p className="rounded-xl border border-dashed border-[var(--line)] p-6 text-center text-[var(--muted)]">Không có phiếu nào khớp.</p>
      ) : (
        <ul className="divide-y divide-[var(--line)] overflow-hidden rounded-xl border border-[var(--line)] bg-[var(--surface)]">
          {rows.map((r) => (
            <li key={r.id}>
              <Link href={`/phieu/${r.id}`} className="flex items-center justify-between gap-3 px-4 py-3 hover:bg-[var(--bg)]">
                <div className="min-w-0">
                  <p className="font-semibold">
                    {r.request_no} <span className="text-xs font-normal text-[var(--muted)]">· {r.companies?.name} · {vi.formType[r.form_type]}</span>
                  </p>
                  <p className="truncate text-sm">{r.request_lines.map((l) => l.name).join(", ") || "—"}</p>
                  <p className="text-xs text-[var(--muted)]">
                    {formatDate(r.request_date)}{r.work_items ? ` · ${r.work_items.name}` : ""}
                  </p>
                </div>
                <StatusBadge status={r.status} label={vi.status[r.status]} />
              </Link>
            </li>
          ))}
        </ul>
      )}
      {pages > 1 && (
        <nav className="flex items-center justify-center gap-2 text-sm">
          {page > 1 && <Link className="rounded-lg border border-[var(--line)] px-3 py-1" href={qs({ page: page - 1 })}>‹ Trước</Link>}
          <span>Trang {page}/{pages}</span>
          {page < pages && <Link className="rounded-lg border border-[var(--line)] px-3 py-1" href={qs({ page: page + 1 })}>Sau ›</Link>}
        </nav>
      )}
    </section>
  );
}
