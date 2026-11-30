import Link from "next/link";
import { supabaseServer } from "@/lib/supabase/server";
import { formatDate, formatNumber } from "@/lib/format";
import { Icon } from "@/components/icons";
import { BaselineImport } from "@/components/baseline-import";
import { Alert, Button, Card, EmptyState, buttonCls, inputCls } from "@/components/ui";
import { AdminShell } from "../admin-guard";
import { LiveSearchForm } from "@/components/live-search-form";

export const metadata = { title: "Lũy kế vật tư" };

type Row = {
  id: string;
  supplier_code: string;
  supplier_name: string;
  name: string;
  unit: string;
  qty: number;
  amount: number | null;
  to_round: number | null;
  as_of: string | null;
  source: string;
  imported_at: string;
  companies: { code: string } | null;
  materials: { id: string; name: string } | null;
};
type SP = Promise<Record<string, string | undefined>>;

const PAGE = 100;
const fold = (s: string) =>
  s.normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/[đĐ]/g, "d").toLowerCase();

export default async function BaselinesPage({ searchParams }: { searchParams: SP }) {
  const sp = await searchParams;
  const q = (sp.q ?? "").trim();
  const co = sp.cty ?? "";
  const unmatched = sp.chua_khop === "1";
  const page = Math.max(1, Number(sp.page ?? 1));
  const sb = await supabaseServer();
  const { data, error } = await sb
    .from("material_baselines")
    .select(
      "id, supplier_code, supplier_name, name, unit, qty, amount, to_round, as_of, source, imported_at, companies(code), materials(id, name)",
    )
    .order("supplier_code")
    .order("name")
    .limit(5000);
  const all = (data ?? []) as unknown as Row[];
  const codes = Array.from(new Set(all.map((r) => r.companies?.code ?? "")))
    .filter(Boolean)
    .sort();
  const fq = fold(q);
  const rows = all.filter(
    (r) =>
      (!co || r.companies?.code === co) &&
      (!unmatched || !r.materials) &&
      (!fq || [r.name, r.supplier_code, r.supplier_name].some((t) => fold(t).includes(fq))),
  );
  const pages = Math.max(1, Math.ceil(rows.length / PAGE));
  const shown = rows.slice((page - 1) * PAGE, page * PAGE);
  const qs = (patch: Record<string, string | number>) => {
    const u = new URLSearchParams(Object.entries(sp).filter(([, v]) => v) as [string, string][]);
    Object.entries(patch).forEach(([k, v]) => u.set(k, String(v)));
    return `?${u.toString()}`;
  };
  const filtered = !!(q || co || unmatched);
  const missing = all.filter((r) => !r.materials).length;
  const sources = Array.from(new Set(all.map((r) => `${r.companies?.code}: ${r.source}`))).sort();
  const lastImport = all.reduce((m, r) => (r.imported_at > m ? r.imported_at : m), "");

  return (
    <AdminShell title="Lũy kế khối lượng vật tư" perm="admin.catalog">
      <Card className="flex flex-col gap-3 text-sm sm:flex-row sm:items-start sm:justify-between">
        <div className="flex flex-col gap-1">
          <p>
            Lũy kế đã báo nợ của từng thầu phụ, theo nhà cung cấp và vật tư. Cột{" "}
            <b>lũy kế kỳ trước</b> trên phiếu đề nghị = lũy kế ở đây + các phiếu đã duyệt có ngày đề
            nghị sau <b>ngày chốt</b> của dòng lũy kế.
          </p>
          <p className="text-[var(--muted)]">
            Nạp file mới sẽ thay toàn bộ lũy kế của các công ty có trong file. Phiếu đã gửi duyệt
            giữ nguyên số đã chụp lúc gửi.
          </p>
          {lastImport && (
            <p className="num text-xs text-[var(--muted)]">
              Nạp lần cuối {formatDate(lastImport)} · {sources.join(" · ")}
            </p>
          )}
        </div>
        <BaselineImport />
      </Card>

      <LiveSearchForm
        role="search"
        className="grid grid-cols-1 gap-2 rounded-xl border border-[var(--line)] bg-[var(--surface)] p-3 sm:grid-cols-[1fr_10rem_auto_auto]"
      >
        <div className="relative">
          <Icon
            name="search"
            className="pointer-events-none absolute top-1/2 left-3 size-4 -translate-y-1/2 text-[var(--muted)]"
          />
          <input
            name="q"
            type="search"
            defaultValue={q}
            placeholder="Tìm vật tư hoặc nhà cung cấp…"
            className={`${inputCls} pl-9`}
            aria-label="Tìm lũy kế"
          />
        </div>
        <select name="cty" defaultValue={co} className={inputCls} aria-label="Công ty">
          <option value="">Mọi công ty</option>
          {codes.map((c) => (
            <option key={c} value={c}>
              {c}
            </option>
          ))}
        </select>
        <label className="flex min-h-11 items-center gap-2 px-1">
          <input
            type="checkbox"
            name="chua_khop"
            value="1"
            defaultChecked={unmatched}
            className="size-4"
          />
          Chưa khớp danh mục ({formatNumber(missing)})
        </label>
        <div className="flex items-center gap-2">
          <Button type="submit" variant="primary" icon="filter">
            Lọc
          </Button>
          {filtered && (
            <Link href="/quan-tri/luy-ke" className={buttonCls("ghost")}>
              Xoá lọc
            </Link>
          )}
        </div>
      </LiveSearchForm>
      <p className="num text-sm text-[var(--muted)]" aria-live="polite">
        {formatNumber(rows.length)} dòng{filtered ? ` / ${formatNumber(all.length)}` : ""}
      </p>

      {error && <Alert>Không tải được lũy kế vật tư.</Alert>}
      {shown.length === 0 ? (
        <EmptyState>
          {filtered
            ? "Không có dòng nào khớp bộ lọc."
            : "Chưa nạp lũy kế. Chọn file .json ở trên để nạp."}
        </EmptyState>
      ) : (
        <Card flush>
          <div className="overflow-x-auto">
            <table className="num w-full text-sm">
              <thead className="bg-[var(--surface-2)] text-xs text-[var(--muted)]">
                <tr>
                  <th scope="col" className="px-4 py-2 text-left font-semibold">
                    Công ty
                  </th>
                  <th scope="col" className="px-2 py-2 text-left font-semibold">
                    Nhà cung cấp
                  </th>
                  <th scope="col" className="px-2 py-2 text-left font-semibold">
                    Vật tư
                  </th>
                  <th scope="col" className="px-2 py-2 text-right font-semibold">
                    Lũy kế
                  </th>
                  <th scope="col" className="px-2 py-2 text-right font-semibold">
                    Giá trị trước thuế
                  </th>
                  <th scope="col" className="px-4 py-2 text-right font-semibold">
                    Đợt · ngày chốt
                  </th>
                </tr>
              </thead>
              <tbody className="divide-y divide-[var(--line)]">
                {shown.map((r) => (
                  <tr key={r.id} className="align-top">
                    <td className="px-4 py-2.5 font-semibold">{r.companies?.code}</td>
                    <td className="px-2 py-2.5" title={r.supplier_name}>
                      {r.supplier_code}
                    </td>
                    <td className="min-w-64 px-2 py-2.5">
                      <p className="font-medium">{r.name}</p>
                      {r.materials ? (
                        r.materials.name !== r.name && (
                          <p className="text-xs text-[var(--muted)]">
                            Khớp:{" "}
                            <Link
                              href={`/vat-tu/${r.materials.id}`}
                              className="underline underline-offset-2 hover:text-[var(--link)]"
                            >
                              {r.materials.name}
                            </Link>
                          </p>
                        )
                      ) : (
                        <p className="text-xs text-amber-700 dark:text-amber-300">
                          Chưa khớp danh mục: chỉ cộng vào phiếu có tên vật tư trùng tên này
                        </p>
                      )}
                    </td>
                    <td className="px-2 py-2.5 text-right whitespace-nowrap">
                      <b>{formatNumber(r.qty)}</b>{" "}
                      <span className="text-[var(--muted)]">{r.unit}</span>
                    </td>
                    <td className="px-2 py-2.5 text-right whitespace-nowrap">
                      {r.amount != null ? formatNumber(r.amount) : "–"}
                    </td>
                    <td className="px-4 py-2.5 text-right whitespace-nowrap text-[var(--muted)]">
                      {r.to_round != null ? `Đợt ${r.to_round} · ` : ""}
                      {formatDate(r.as_of)}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </Card>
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
    </AdminShell>
  );
}
