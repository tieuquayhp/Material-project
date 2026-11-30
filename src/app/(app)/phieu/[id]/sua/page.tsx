import { notFound } from "next/navigation";
import { supabaseServer } from "@/lib/supabase/server";
import { allCompanies, getCatalog, getMe } from "@/lib/data";
import { RequestForm } from "@/components/request-form/request-form";
import { lineFromDb } from "@/components/request-form/defaults";
import { Alert, PageHeader } from "@/components/ui";

export default async function EditRequestPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const sb = await supabaseServer();
  const [me, catalog, { data: r }] = await Promise.all([
    getMe(),
    getCatalog(),
    sb
      .from("requests")
      .select("*, request_lines(*)")
      .eq("id", id)
      .order("line_no", { referencedTable: "request_lines" })
      .single(),
  ]);
  if (!r) notFound();
  if (r.status !== "draft")
    return <Alert>Phiếu không còn ở trạng thái Nháp nên không sửa được.</Alert>;
  return (
    <section className="flex flex-col gap-4">
      <PageHeader
        title={<span className="num">Sửa phiếu {r.request_no}</span>}
        back={{ href: `/phieu/${r.id}`, label: "Về phiếu" }}
      />
      <RequestForm
        catalog={catalog}
        lockCompany={!allCompanies(me)}
        initial={{
          id: r.id,
          requestNo: `${r.request_no_seq}${r.request_no_variant ?? ""}`,
          formType: r.form_type,
          companyId: r.company_id,
          requestDate: r.request_date,
          roundLabel: r.round_label,
          workItemId: r.work_item_id ?? "",
          requesterName: r.requester_name,
          requesterPosition: r.requester_position,
          deliveryPlace: r.delivery_place,
          receiverName: r.receiver_name,
          debitCompanyText: r.debit_company_text,
          expectedDate: r.expected_date ?? "",
          note: r.note,
          lines: (r.request_lines as Record<string, unknown>[]).map(lineFromDb),
        }}
      />
    </section>
  );
}
