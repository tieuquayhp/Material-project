import Link from "next/link";
import { notFound } from "next/navigation";
import { supabaseServer } from "@/lib/supabase/server";
import { formatDate } from "@/lib/format";
import { DOC_CFG, docDate, docUnits, fold, isKind, type DocRow } from "@/lib/docs";
import { Icon } from "@/components/icons";
import { DocTabs } from "@/components/doc-tabs";
import { DocCopyCsv } from "@/components/doc-copy-csv";
import { LiveSearchForm } from "@/components/live-search-form";
import { Alert, Button, EmptyState, LinkButton, PageHeader, RowList, buttonCls, inputCls, rowLinkCls } from "@/components/ui";
import { canWriteDocs } from "@/lib/doc-access";
import { can, getMe } from "@/lib/data";
import { NoAccess } from "@/components/no-access";

type SP = Promise<Record<string, string | undefined>>;
export const metadata = { title: "Sổ văn bản" };

export default async function DocListPage({ params, searchParams }: { params: Promise<{ kind: string }>; searchParams: SP }) {
  const { kind } = await params;
  if (!isKind(kind)) notFound();
  const sp = await searchParams;
  const cfg = DOC_CFG[kind];
  const q = (sp.q ?? "").trim();
  const yr = sp.nam ?? "";
  const mo = sp.thang ?? "";
  const un = sp.dv ?? "";
  const fl = sp.tep ?? "";
  const from = sp.tu ?? "";
  const to = sp.den ?? "";
  const me = await getMe();
  if (!can(me, "docs.view") && !(await canWriteDocs())) return <NoAccess what="sổ văn bản" />;
  const sb = await supabaseServer();
  const [{ data, error }, { data: fdata }, canWrite] = await Promise.all([
    sb.from(cfg.table).select("id, no, code, content, received_date, issuer, issued_date, recipients").order(cfg.dateCol, { ascending: false }).order("no", { ascending: false }).limit(5000),
    sb.from("doc_files").select(`${cfg.fileFk}`).is("deleted_at", null).limit(20000),
    canWriteDocs(),
  ]);
  const all = (data ?? []) as unknown as DocRow[];
  const withFile = new Set(((fdata ?? []) as unknown as Record<string, string | null>[]).map((f) => f[cfg.fileFk]));
  const words = fold(q).split(/\s+/).filter(Boolean);
  const hay = (r: DocRow) =>
    fold([r.no, r.code, r.content, docUnits(r, kind).join(" "), formatDate(docDate(r, kind)), docDate(r, kind)].join(" "));
  const rows = all.filter((r) => {
    const d = docDate(r, kind);
    if (yr && d.slice(0, 4) !== yr) return false;
    if (mo && d.slice(5, 7) !== mo) return false;
    if (from && d < from) return false;
    if (to && d > to) return false;
    if (un && !docUnits(r, kind).includes(un)) return false;
    if (fl === "co" && !withFile.has(r.id)) return false;
    if (fl === "khong" && withFile.has(r.id)) return false;
    if (!words.length) return true;
    const h = hay(r);
    return words.every((w) => h.includes(w));
  });
  const years = Array.from(new Set(all.map((r) => docDate(r, kind).slice(0, 4)).filter(Boolean))).sort().reverse();
  const units = Array.from(new Set(all.flatMap((r) => docUnits(r, kind)))).sort((a, b) => a.localeCompare(b, "vi"));
  const filtered = !!(q || yr || mo || un || fl || from || to);
  const csvCell = (v: string) => `"${v.replaceAll('"', '""')}"`;
  const csv = [
    ["Số", cfg.dateLabel, kind === "den" ? "Đơn vị phát hành" : "Nơi nhận", "Mã công văn", "Nội dung"],
    ...rows.map((r) => [String(r.no), formatDate(docDate(r, kind)), docUnits(r, kind).join("; "), r.code, r.content]),
  ]
    .map((l) => l.map(csvCell).join(","))
    .join("\n");

  return (
    <section className="flex flex-col gap-4">
      <DocTabs />
      <PageHeader title={cfg.label}>
        <DocCopyCsv csv={csv} />
        {canWrite && (
          <LinkButton href={`/van-ban/${kind}/moi`} icon="plus" primary>
            Thêm văn bản
          </LinkButton>
        )}
      </PageHeader>

      <LiveSearchForm role="search" className="grid grid-cols-1 gap-2 rounded-xl border border-[var(--line)] bg-[var(--surface)] p-3 sm:grid-cols-2 lg:grid-cols-4">
        <div className="relative sm:col-span-2 lg:col-span-4">
          <Icon name="search" className="pointer-events-none absolute top-1/2 left-3 size-4 -translate-y-1/2 text-[var(--muted)]" />
          <input name="q" type="search" defaultValue={q} placeholder="Tìm theo số, mã, nội dung, đơn vị… (gõ không dấu cũng được)" className={`${inputCls} pl-9`} aria-label="Tìm văn bản" />
        </div>
        <select name="nam" defaultValue={yr} className={inputCls} aria-label="Năm">
          <option value="">Tất cả năm</option>
          {years.map((y) => (
            <option key={y}>{y}</option>
          ))}
        </select>
        <select name="thang" defaultValue={mo} className={inputCls} aria-label="Tháng">
          <option value="">Tất cả tháng</option>
          {Array.from({ length: 12 }, (_, i) => String(i + 1).padStart(2, "0")).map((m) => (
            <option key={m} value={m}>
              Tháng {m}
            </option>
          ))}
        </select>
        <select name="dv" defaultValue={un} className={inputCls} aria-label={cfg.unitLabel}>
          <option value="">{cfg.unitLabel}: tất cả</option>
          {units.map((u) => (
            <option key={u}>{u}</option>
          ))}
        </select>
        <select name="tep" defaultValue={fl} className={inputCls} aria-label="Đính kèm">
          <option value="">Đính kèm: tất cả</option>
          <option value="co">Có tệp</option>
          <option value="khong">Chưa có tệp</option>
        </select>
        <label className="flex flex-col gap-1 text-xs text-[var(--muted)]">
          Từ ngày
          <input name="tu" type="date" defaultValue={from} className={inputCls} />
        </label>
        <label className="flex flex-col gap-1 text-xs text-[var(--muted)]">
          Đến ngày
          <input name="den" type="date" defaultValue={to} className={inputCls} />
        </label>
        <div className="flex items-end gap-2 sm:col-span-2">
          <Button type="submit" variant="primary" icon="filter">
            Lọc
          </Button>
          {filtered && (
            <Link href={`/van-ban/${kind}`} className={buttonCls("ghost")}>
              Xoá lọc
            </Link>
          )}
        </div>
      </LiveSearchForm>

      {error && <Alert>Không tải được danh sách văn bản.</Alert>}
      <p className="num text-sm text-[var(--muted)]">
        {rows.length} / {all.length} văn bản
      </p>
      {rows.length === 0 ? (
        <EmptyState>{all.length ? "Không có văn bản nào khớp bộ lọc." : "Chưa có văn bản. Bấm “Thêm văn bản” để nhập bản ghi đầu tiên."}</EmptyState>
      ) : (
        <RowList>
          {rows.map((r) => (
            <li key={r.id}>
              <Link href={`/van-ban/${kind}/${r.id}`} className={rowLinkCls}>
                <div className="flex min-w-0 flex-1 flex-col gap-0.5">
                  <p className="flex flex-wrap items-baseline gap-x-2">
                    <span className="num font-semibold">Số {r.no}</span>
                    {r.code && <span className="num text-xs text-[var(--muted)]">{r.code}</span>}
                    <span className="num text-xs text-[var(--muted)]">{formatDate(docDate(r, kind))}</span>
                  </p>
                  <p className="line-clamp-2 text-sm">{r.content}</p>
                  {docUnits(r, kind).length > 0 && <p className="truncate text-xs text-[var(--muted)]">{docUnits(r, kind).join(" · ")}</p>}
                </div>
                <div className="flex shrink-0 items-center gap-2 text-[var(--muted)]">
                  {withFile.has(r.id) && <Icon name="file" className="size-4" />}
                  <Icon name="right" className="hidden size-4 sm:block" />
                </div>
              </Link>
            </li>
          ))}
        </RowList>
      )}
    </section>
  );
}
