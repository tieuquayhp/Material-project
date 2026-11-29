import { notFound } from "next/navigation";
import { supabaseServer } from "@/lib/supabase/server";
import { can, getMe } from "@/lib/data";
import { loadContractFormData } from "@/lib/contract-data";
import { CONTRACT_SELECT, emptyContractLine, type ContractRow } from "@/lib/contracts";
import { ContractForm } from "@/components/contract-form";
import { Alert, PageHeader } from "@/components/ui";

export const metadata = { title: "Sửa hợp đồng NCC" };

export default async function EditContractPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const sb = await supabaseServer();
  const [me, d, { data }, lines, comps, pos, apps] = await Promise.all([
    getMe(),
    loadContractFormData(id),
    sb.from("supplier_contracts_v").select(CONTRACT_SELECT).eq("id", id).maybeSingle(),
    sb.from("supplier_contract_lines").select("material_id, unit, qty, note").eq("contract_id", id).order("line_no"),
    sb.from("supplier_contract_companies").select("company_id").eq("contract_id", id),
    sb.from("purchase_orders").select("id", { count: "exact", head: true }).eq("contract_id", id),
    sb.from("supplier_contracts").select("id", { count: "exact", head: true }).eq("parent_id", id),
  ]);
  if (!data) notFound();
  const c = data as unknown as ContractRow;
  const back = { href: `/hop-dong/${id}`, label: c.contract_no };
  if (!can(me, "contracts.write") || c.cancelled_at)
    return (
      <section className="flex flex-col gap-4">
        <PageHeader title={`Sửa hợp đồng ${c.contract_no}`} back={back} />
        <Alert>{c.cancelled_at ? "Hợp đồng đã huỷ nên không sửa được." : "Bạn không có quyền sửa hợp đồng."}</Alert>
      </section>
    );
  const ls = (lines.data ?? []).map((l) => ({
    ...emptyContractLine(),
    materialId: l.material_id as string,
    unit: (l.unit as string) ?? "",
    qty: l.qty == null ? "" : String(l.qty),
    note: (l.note as string) ?? "",
  }));
  return (
    <section className="flex flex-col gap-4">
      <PageHeader title={`Sửa hợp đồng ${c.contract_no}`} back={back} />
      <ContractForm
        id={id}
        suppliers={d.suppliers}
        companies={d.companies}
        materials={d.materials}
        parents={d.parents}
        supplierLocked={(pos.count ?? 0) > 0 || (apps.count ?? 0) > 0}
        initial={{
          contractNo: c.contract_no,
          kind: c.kind,
          parentId: c.parent_id ?? "",
          supplierId: c.supplier_id,
          signedDate: c.signed_date ?? "",
          validFrom: c.valid_from ?? "",
          validTo: c.valid_to ?? "",
          note: c.note ?? "",
          companyIds: (comps.data ?? []).map((x) => x.company_id as string),
          lines: ls.length ? ls : [emptyContractLine()],
        }}
      />
    </section>
  );
}
