import Link from "next/link";
import { supabaseServer } from "@/lib/supabase/server";
import { can, getMe } from "@/lib/data";
import { NoAccess } from "@/components/no-access";
import { formatNumber } from "@/lib/format";
import { Icon } from "@/components/icons";
import { RequestTabs } from "@/components/request-tabs";
import { LiveSearchForm } from "@/components/live-search-form";
import {
  Alert,
  Button,
  EmptyState,
  LinkButton,
  PageHeader,
  buttonCls,
  inputCls,
} from "@/components/ui";

export const metadata = { title: "Vật tư" };

type Offer = {
  unit_price: number | null;
  vat_rate: number | null;
  note: string | null;
  suppliers: { id: string; code: string | null; name: string } | null;
};
type Mat = {
  id: string;
  code: string | null;
  name: string;
  unit: string;
  aliases: string[];
  is_active: boolean;
  supplier_materials: Offer[];
};
type SP = Promise<Record<string, string | undefined>>;

const PAGE = 50;
// so khớp không dấu, không phân biệt hoa thường
const fold = (s: string) =>
  s.normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/đ/g, "d").replace(/Đ/g, "d").toLowerCase();

export default async function MaterialsCatalogPage({ searchParams }: { searchParams: SP }) {
  const sp = await searchParams;
  const q = (sp.q ?? "").trim();
  const ncc = sp.ncc ?? "";
  const page = Math.max(1, Number(sp.page ?? 1));
  const [me, sb] = await Promise.all([getMe(), supabaseServer()]);
  const [{ data, error }, { data: sups }] = await Promise.all([
    sb
      .from("materials")
      .select(
        "id, code, name, unit, aliases, is_active, supplier_materials(unit_price, vat_rate, note, suppliers(id, code, name))",
      )
      .order("name")
      .limit(5000),
    sb.from("suppliers").select("id, code, name").order("name"),
  ]);
  const all = (data ?? []) as unknown as Mat[];

  const fq = fold(q);
  const rows = all.filter(
    (m) =>
      (!ncc || m.supplier_materials.some((o) => o.suppliers?.id === ncc)) &&
      (!fq || [m.name, m.code ?? "", ...m.aliases].some((t) => fold(t).includes(fq))),
  );
  const perSupplier = new Map<string, number>();
  all.forEach((m) =>
    m.supplier_materials.forEach((o) => {
      const id = o.suppliers?.id;
      if (id) perSupplier.set(id, (perSupplier.get(id) ?? 0) + 1);
    }),
  );
  const pages = Math.max(1, Math.ceil(rows.length / PAGE));
  const shown = rows.slice((page - 1) * PAGE, page * PAGE);
  const qs = (patch: Record<string, string | number>) => {
    const u = new URLSearchParams(Object.entries(sp).filter(([, v]) => v) as [string, string][]);
    Object.entries(patch).forEach(([k, v]) => u.set(k, String(v)));
    return `?${u.toString()}`;
  };
  const filtered = !!(q || ncc);

  if (!can(me, "materials.view")) return <NoAccess what="danh mục vật tư" />;
  return (
    <section className="flex flex-col gap-4">
      <RequestTabs />
      <PageHeader title="Danh mục vật tư">
        {can(me, "materials.write") && (
          <LinkButton href="/vat-tu/moi" icon="plus" primary>
            Thêm vật tư
          </LinkButton>
        )}
      </PageHeader>

      <LiveSearchForm
        role="search"
        className="grid grid-cols-1 gap-2 rounded-xl border border-[var(--line)] bg-[var(--surface)] p-3 sm:grid-cols-[1fr_minmax(0,18rem)_auto]"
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
            placeholder="Tìm tên, mã hoặc tên gọi khác…"
            className={`${inputCls} pl-9`}
            aria-label="Tìm vật tư"
          />
        </div>
        <select name="ncc" defaultValue={ncc} className={inputCls} aria-label="Nhà cung cấp">
          <option value="">Mọi nhà cung cấp</option>
          {(sups ?? []).map((s) => (
            <option key={s.id} value={s.id}>
              {s.name} ({perSupplier.get(s.id) ?? 0})
            </option>
          ))}
        </select>
        <div className="flex items-center gap-2">
          <Button type="submit" variant="primary" icon="filter">
            Lọc
          </Button>
          {filtered && (
            <Link href="/vat-tu" className={buttonCls("ghost")}>
              Xoá lọc
            </Link>
          )}
        </div>
      </LiveSearchForm>
      <p className="num text-sm text-[var(--muted)]" aria-live="polite">
        {formatNumber(rows.length)} vật tư
        {filtered ? ` / ${formatNumber(all.length)}` : ""} · {formatNumber(sups?.length ?? 0)} nhà
        cung cấp
      </p>

      {error && <Alert>Không tải được danh mục vật tư.</Alert>}
      {shown.length === 0 ? (
        <EmptyState
          action={
            filtered ? (
              <Link href="/vat-tu" className={buttonCls("ghost")}>
                Xoá bộ lọc
              </Link>
            ) : undefined
          }
        >
          {filtered ? "Không có vật tư nào khớp bộ lọc." : "Chưa có vật tư nào trong danh mục."}
        </EmptyState>
      ) : (
        <ul className="divide-y divide-[var(--line)] overflow-hidden rounded-xl border border-[var(--line)] bg-[var(--surface)]">
          {shown.map((m) => (
            <li
              key={m.id}
              className="flex flex-col gap-2 px-4 py-3 sm:flex-row sm:items-start sm:gap-4"
            >
              <div className="flex min-w-0 flex-1 flex-col gap-0.5">
                <p className="flex flex-wrap items-baseline gap-x-2">
                  <Link
                    href={`/vat-tu/${m.id}`}
                    className="font-semibold text-[var(--fg)] underline-offset-2 hover:text-[var(--link)] hover:underline"
                  >
                    {m.name}
                  </Link>
                  <span className="text-xs text-[var(--muted)]">
                    {m.unit}
                    {m.code ? ` · ${m.code}` : ""}
                    {m.is_active ? "" : " · ngừng dùng"}
                  </span>
                </p>
                {m.aliases.length > 0 && (
                  <p className="text-xs text-[var(--muted)]">Tên khác: {m.aliases.join("; ")}</p>
                )}
              </div>
              <ul className="flex flex-wrap gap-1.5 sm:max-w-[50%] sm:justify-end">
                {m.supplier_materials.map((o, i) => (
                  <li
                    key={o.suppliers?.id ?? i}
                    title={[o.suppliers?.name, o.note].filter(Boolean).join("\n")}
                    className="inline-flex items-center gap-1 rounded-full bg-[var(--surface-2)] px-2.5 py-1 text-xs"
                  >
                    <span className="font-semibold">{o.suppliers?.code ?? o.suppliers?.name}</span>
                    {o.unit_price != null && (
                      <span className="num text-[var(--muted)]">
                        {formatNumber(o.unit_price)} đ{o.vat_rate != null ? ` +${o.vat_rate}%` : ""}
                      </span>
                    )}
                  </li>
                ))}
              </ul>
            </li>
          ))}
        </ul>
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
    </section>
  );
}
