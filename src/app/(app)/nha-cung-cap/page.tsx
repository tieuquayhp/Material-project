import Link from "next/link";
import { can, getMe } from "@/lib/data";
import { NoAccess } from "@/components/no-access";
import { supabaseServer } from "@/lib/supabase/server";
import { formatNumber } from "@/lib/format";
import { Icon } from "@/components/icons";
import { RequestTabs } from "@/components/request-tabs";
import { SUPPLIER_SELECT, type SupplierRow } from "@/components/catalog-fields";
import { LiveSearchForm } from "@/components/live-search-form";
import {
  Alert,
  Button,
  EmptyState,
  LinkButton,
  PageHeader,
  RowList,
  buttonCls,
  inputCls,
  rowLinkCls,
} from "@/components/ui";

export const metadata = { title: "Nhà cung cấp" };

type Row = SupplierRow & {
  supplier_materials: { count: number }[];
  purchase_orders: { count: number }[];
};
// so khớp không dấu, không phân biệt hoa thường
const fold = (s: string) =>
  s.normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/[đĐ]/g, "d").toLowerCase();

export default async function SuppliersPage({
  searchParams,
}: {
  searchParams: Promise<{ q?: string; tat?: string }>;
}) {
  const { q = "", tat } = await searchParams;
  const [me, sb] = await Promise.all([getMe(), supabaseServer()]);
  const { data, error } = await sb
    .from("suppliers")
    .select(`${SUPPLIER_SELECT}, supplier_materials(count), purchase_orders(count)`)
    .order("name");
  const all = (data ?? []) as unknown as Row[];
  const fq = fold(q.trim());
  const rows = all.filter(
    (s) =>
      (tat === "1" || s.is_active) &&
      (!fq ||
        [s.name, s.code ?? "", s.tax_code ?? "", s.contact_name, s.phone].some((t) =>
          fold(t).includes(fq),
        )),
  );
  const inactive = all.filter((s) => !s.is_active).length;
  const filtered = !!q.trim() || tat === "1";

  if (!can(me, "materials.view")) return <NoAccess what="danh mục nhà cung cấp" />;
  return (
    <section className="flex flex-col gap-4">
      <RequestTabs />
      <PageHeader title="Nhà cung cấp">
        {can(me, "materials.write") && (
          <LinkButton href="/nha-cung-cap/moi" icon="plus" primary>
            Thêm nhà cung cấp
          </LinkButton>
        )}
      </PageHeader>

      <LiveSearchForm
        role="search"
        className="flex flex-wrap items-center gap-2 rounded-xl border border-[var(--line)] bg-[var(--surface)] p-3"
      >
        <div className="relative min-w-0 flex-1 basis-60">
          <Icon
            name="search"
            className="pointer-events-none absolute top-1/2 left-3 size-4 -translate-y-1/2 text-[var(--muted)]"
          />
          <input
            name="q"
            type="search"
            defaultValue={q}
            placeholder="Tìm tên, mã, MST, người liên hệ…"
            className={`${inputCls} pl-9`}
            aria-label="Tìm nhà cung cấp"
          />
        </div>
        {inactive > 0 && (
          <label className="inline-flex min-h-10 items-center gap-2 text-sm">
            <input
              type="checkbox"
              name="tat"
              value="1"
              defaultChecked={tat === "1"}
              className="size-4 accent-[var(--accent)]"
            />
            Hiện cả NCC ngừng dùng ({inactive})
          </label>
        )}
        <Button type="submit" variant="primary" icon="filter">
          Lọc
        </Button>
        {filtered && (
          <Link href="/nha-cung-cap" className={buttonCls("ghost")}>
            Xoá lọc
          </Link>
        )}
      </LiveSearchForm>
      <p className="num text-sm text-[var(--muted)]" aria-live="polite">
        {formatNumber(rows.length)} nhà cung cấp
      </p>

      {error && <Alert>Không tải được danh sách nhà cung cấp.</Alert>}
      {rows.length === 0 ? (
        <EmptyState>
          {filtered ? "Không có nhà cung cấp nào khớp." : "Chưa có nhà cung cấp nào."}
        </EmptyState>
      ) : (
        <RowList>
          {rows.map((s) => (
            <li key={s.id}>
              <Link href={`/nha-cung-cap/${s.id}`} className={rowLinkCls}>
                <span className="min-w-0">
                  <span className="block font-semibold">
                    {s.name}
                    {!s.is_active && (
                      <span className="ml-2 text-xs font-normal text-[var(--muted)]">
                        ngừng dùng
                      </span>
                    )}
                  </span>
                  <span className="num block truncate text-xs text-[var(--muted)]">
                    {[s.code, s.tax_code && `MST ${s.tax_code}`, s.contact_name, s.phone]
                      .filter(Boolean)
                      .join(" · ") || "Chưa có thông tin liên hệ"}
                  </span>
                </span>
                <span className="num flex shrink-0 flex-col items-end text-xs text-[var(--muted)]">
                  <span>{formatNumber(s.supplier_materials[0]?.count ?? 0)} vật tư</span>
                  <span>{formatNumber(s.purchase_orders[0]?.count ?? 0)} đơn</span>
                </span>
              </Link>
            </li>
          ))}
        </RowList>
      )}
    </section>
  );
}
