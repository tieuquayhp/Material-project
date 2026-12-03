import { notFound } from "next/navigation";
import { supabaseServer } from "@/lib/supabase/server";
import { DOC_CFG, DOC_FILE_COLS, docDate, isKind, type DocFile, type DocRow } from "@/lib/docs";
import { canWriteDocs } from "@/lib/doc-access";
import { formatDate } from "@/lib/format";
import { DocForm } from "@/components/doc-form";
import { Card, PageHeader } from "@/components/ui";
import { DocFileLinks } from "@/components/doc-file-links";

export default async function DocPage({ params }: { params: Promise<{ kind: string; id: string }> }) {
  const { kind, id } = await params;
  if (!isKind(kind) || !/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const cfg = DOC_CFG[kind];
  const sb = await supabaseServer();
  const [{ data: row }, { data: files }, canWrite, { data: opts }] = await Promise.all([
    sb.from(cfg.table).select("id, no, code, content, received_date, issuer, issued_date, recipients").eq("id", id).maybeSingle(),
    sb.from("doc_files").select(DOC_FILE_COLS).eq(cfg.fileFk, id).is("deleted_at", null).order("uploaded_at"),
    canWriteDocs(),
    sb.from("doc_options").select("value").eq("kind", kind).order("value"),
  ]);
  if (!row) notFound();
  const r = row as unknown as DocRow;
  const fl = (files ?? []) as unknown as DocFile[];
  const title = `${cfg.label} số ${r.no}`;
  if (canWrite)
    return (
      <section className="flex flex-col gap-4">
        <PageHeader title={title} back={{ href: `/van-ban/${kind}`, label: cfg.label }} />
        <DocForm
          kind={kind}
          options={(opts ?? []).map((o) => o.value as string)}
          initial={{
            id: r.id,
            no: String(r.no),
            date: docDate(r, kind),
            issuer: r.issuer ?? "",
            issuedDate: kind === "den" ? (r.issued_date ?? "") : "",
            code: r.code,
            content: r.content,
            recipients: r.recipients ?? [],
            files: fl,
          }}
        />
      </section>
    );
  // người chỉ xem: hiển thị thông tin, không có form
  const info: [string, string][] = [
    ["Số công văn", String(r.no)],
    [cfg.dateLabel, formatDate(docDate(r, kind))],
    ...(kind === "den" ? ([["Đơn vị phát hành", r.issuer ?? ""], ["Ngày phát hành", formatDate(r.issued_date)]] as [string, string][]) : []),
    ["Mã công văn", r.code],
    ...(kind === "di" ? ([["Nơi nhận", (r.recipients ?? []).join("; ")]] as [string, string][]) : []),
    ["Nội dung", r.content],
  ];
  return (
    <section className="flex flex-col gap-4">
      <PageHeader title={title} back={{ href: `/van-ban/${kind}`, label: cfg.label }} />
      <Card>
        <dl className="grid grid-cols-1 gap-x-6 gap-y-3 text-sm sm:grid-cols-2">
          {info
            .filter(([, v]) => v)
            .map(([k, v]) => (
              <div key={k} className={k === "Nội dung" ? "sm:col-span-2" : undefined}>
                <dt className="text-xs text-[var(--muted)]">{k}</dt>
                <dd className="mt-0.5 font-medium break-words whitespace-pre-wrap">{v}</dd>
              </div>
            ))}
        </dl>
      </Card>
      <DocFileLinks files={fl} />
    </section>
  );
}
