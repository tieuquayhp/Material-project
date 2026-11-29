import { supabaseServer } from "@/lib/supabase/server";
import { formatDate, formatNumber } from "@/lib/format";
import { Card } from "@/components/ui";

type Ev = {
  id: string;
  seq_cum: number;
  round_no: number | null;
  request_no: string;
  request_date: string | null;
  note: string;
  needs_check: boolean;
  state: string;
  company_id: string;
  ma_ncc: string;
  companies: { code: string; name: string } | null;
};
type Line = {
  company_id: string;
  round_no: number;
  ma_ncc: string;
  item_name: string;
  name_key: string;
  occurrence: number;
  unit: string;
  doc_date: string | null;
  qty_period: number;
  qty_cum: number;
  amount_cum: number;
  material_id: string | null;
};

/**
 * Lần cấp hàng (từ tracking) của một NCC theo từng công ty: lần thứ N, đợt, ngày, vật tư, khối lượng;
 * kèm lũy kế từng vật tư (dòng đợt lớn nhất). RLS tự lọc theo quyền volume.view và phạm vi công ty.
 */
export async function SupplierSupply({ supplierId }: { supplierId: string }) {
  const sb = await supabaseServer();
  const [{ data: evs }, { data: lines }] = await Promise.all([
    sb
      .from("tracking_supply_events")
      .select("id, seq_cum, round_no, request_no, request_date, note, needs_check, state, company_id, ma_ncc, companies(code, name)")
      .eq("supplier_id", supplierId)
      .order("seq_cum")
      .limit(2000),
    sb
      .from("tracking_debit_lines")
      .select("company_id, round_no, ma_ncc, item_name, name_key, occurrence, unit, doc_date, qty_period, qty_cum, amount_cum, material_id")
      .eq("supplier_id", supplierId)
      .eq("state", "active")
      .order("round_no")
      .order("item_name")
      .limit(10000),
  ]);
  const events = (evs ?? []) as unknown as Ev[];
  const all = (lines ?? []) as Line[];
  if (!events.length && !all.length) return null;

  const companies = new Map<string, { code: string; name: string }>();
  events.forEach((e) => e.companies && companies.set(e.company_id, e.companies));
  const { data: cos } = await sb.from("companies").select("id, code, name");
  (cos ?? []).forEach((c) => all.some((l) => l.company_id === c.id) && companies.set(c.id, c));

  return (
    <Card flush>
      <div className="border-b border-[var(--line)] px-4 py-3">
        <h2 className="text-base font-semibold">Lần cấp hàng (theo tracking)</h2>
        <p className="text-xs text-[var(--muted)]">
          Số liệu nạp từ thư mục Du lieu luy ke, chỉ đọc. Muốn sửa thì sửa tracking rồi nạp lại.
        </p>
      </div>
      <div className="flex flex-col divide-y divide-[var(--line)]">
        {[...companies].sort(([, a], [, b]) => a.code.localeCompare(b.code)).map(([cid, co]) => {
          const ev = events.filter((e) => e.company_id === cid);
          const ls = all.filter((l) => l.company_id === cid);
          // lũy kế: mỗi vật tư lấy dòng đợt lớn nhất (rồi occurrence lớn nhất)
          const cum = new Map<string, Line>();
          for (const l of ls) {
            const k = `${l.ma_ncc}|${l.name_key}`;
            const c = cum.get(k);
            if (!c || l.round_no > c.round_no || (l.round_no === c.round_no && l.occurrence > c.occurrence)) cum.set(k, l);
          }
          const rounds = new Set(ev.map((e) => e.round_no));
          const extraRounds = Array.from(new Set(ls.map((l) => l.round_no))).filter((r) => !rounds.has(r));
          return (
            <details key={cid} className="group px-4 py-3" open={companies.size === 1}>
              <summary className="flex cursor-pointer items-center justify-between gap-2 text-sm font-semibold">
                <span>
                  {co.name} <span className="font-normal text-[var(--muted)]">({co.code})</span>
                </span>
                <span className="num text-xs font-normal text-[var(--muted)]">
                  {formatNumber(ev.filter((e) => e.state === "active").length)} lần cấp · {formatNumber(cum.size)} vật tư
                </span>
              </summary>
              <ol className="mt-3 flex flex-col gap-3">
                {ev.map((e) => {
                  const items = ls.filter((l) => l.round_no === e.round_no && l.ma_ncc === e.ma_ncc);
                  return (
                    <li
                      key={e.id}
                      className={`rounded-lg border border-[var(--line)] p-3 text-sm ${e.state === "removed" ? "opacity-60" : ""}`}
                    >
                      <p className="flex flex-wrap items-center gap-x-2 gap-y-1">
                        <b>Lần cấp thứ {String(e.seq_cum).padStart(2, "0")}</b>
                        {e.round_no != null && <span className="text-[var(--muted)]">· Đợt {e.round_no}</span>}
                        {e.request_no && <span className="num text-[var(--muted)]">· PĐN {e.request_no}</span>}
                        {e.request_date && <span className="num text-[var(--muted)]">· {formatDate(e.request_date)}</span>}
                        {e.needs_check && (
                          <span className="rounded-full bg-amber-500/15 px-2 py-0.5 text-xs font-semibold text-amber-900 dark:text-amber-300">
                            Cần kiểm tra
                          </span>
                        )}
                        {e.state === "removed" && (
                          <span className="rounded-full bg-[var(--surface-2)] px-2 py-0.5 text-xs">Không còn trong tracking</span>
                        )}
                      </p>
                      {e.note && <p className="mt-1 text-xs break-words text-[var(--muted)]">{e.note}</p>}
                      {items.length > 0 && (
                        <ul className="mt-2 flex flex-col gap-1">
                          {items.map((l) => (
                            <li key={`${l.name_key}-${l.occurrence}`} className="flex justify-between gap-3">
                              <span className="min-w-0 break-words">{l.item_name}</span>
                              <span className="num shrink-0 text-right whitespace-nowrap">
                                {formatNumber(l.qty_period)} <span className="text-[var(--muted)]">{l.unit}</span>
                              </span>
                            </li>
                          ))}
                        </ul>
                      )}
                    </li>
                  );
                })}
                {extraRounds.length > 0 && (
                  <li className="text-xs text-[var(--muted)]">
                    Có dòng báo nợ ở đợt {extraRounds.join(", ")} chưa có trong file lần cấp hàng.
                  </li>
                )}
              </ol>
              <div className="mt-4">
                <p className="mb-1 text-xs font-semibold text-[var(--muted)]">Lũy kế đã báo nợ</p>
                <ul className="flex flex-col divide-y divide-[var(--line)] text-sm">
                  {[...cum.values()]
                    .sort((a, b) => a.item_name.localeCompare(b.item_name, "vi"))
                    .map((l) => (
                      <li key={`${l.ma_ncc}|${l.name_key}`} className="flex justify-between gap-3 py-1.5">
                        <span className="min-w-0 break-words">
                          {l.item_name}
                          {!l.material_id && (
                            <span className="ml-1 text-xs text-amber-700 dark:text-amber-300">(chưa khớp danh mục)</span>
                          )}
                        </span>
                        <span className="num shrink-0 text-right whitespace-nowrap">
                          <b>{formatNumber(l.qty_cum)}</b> <span className="text-[var(--muted)]">{l.unit}</span>
                          <span className="block text-xs text-[var(--muted)]">
                            Đợt {l.round_no} · {formatNumber(l.amount_cum)} đ
                          </span>
                        </span>
                      </li>
                    ))}
                </ul>
              </div>
            </details>
          );
        })}
      </div>
    </Card>
  );
}
