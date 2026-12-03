import { notFound } from "next/navigation";
import { supabaseServer } from "@/lib/supabase/server";
import { DOC_CFG, isKind, nextDocNo } from "@/lib/docs";
import { canWriteDocs } from "@/lib/doc-access";
import { DocForm } from "@/components/doc-form";
import { NoAccess } from "@/components/no-access";
import { PageHeader } from "@/components/ui";

export default async function NewDocPage({ params }: { params: Promise<{ kind: string }> }) {
  const { kind } = await params;
  if (!isKind(kind)) notFound();
  if (!(await canWriteDocs())) return <NoAccess what="thêm văn bản (cần quyền Thêm, sửa, xoá văn bản)" />;
  const sb = await supabaseServer();
  const cfg = DOC_CFG[kind];
  const [{ data: nos }, { data: opts }] = await Promise.all([
    sb.from(cfg.table).select("no").order("no", { ascending: false }).limit(1),
    sb.from("doc_options").select("value").eq("kind", kind).order("value"),
  ]);
  const today = new Date();
  const iso = `${today.getFullYear()}-${String(today.getMonth() + 1).padStart(2, "0")}-${String(today.getDate()).padStart(2, "0")}`;
  return (
    <section className="flex flex-col gap-4">
      <PageHeader title={`Thêm ${cfg.label.toLowerCase()}`} back={{ href: `/van-ban/${kind}`, label: cfg.label }} />
      <DocForm
        kind={kind}
        options={(opts ?? []).map((o) => o.value as string)}
        initial={{ no: String(nextDocNo((nos ?? []) as { no: number }[])), date: iso, issuer: "", issuedDate: "", code: "", content: "", recipients: [], files: [] }}
      />
    </section>
  );
}
