import { can, getMe } from "@/lib/data";
import { loadContractFormData } from "@/lib/contract-data";
import { emptyContractLine } from "@/lib/contracts";
import { ContractForm } from "@/components/contract-form";
import { Alert, PageHeader } from "@/components/ui";

export const metadata = { title: "Thêm hợp đồng NCC" };

export default async function NewContractPage({ searchParams }: { searchParams: Promise<{ ncc?: string; goc?: string }> }) {
  const { ncc, goc } = await searchParams;
  const [me, d] = await Promise.all([getMe(), loadContractFormData()]);
  const parent = goc ? d.parents.find((c) => c.id === goc) : undefined;
  return (
    <section className="flex flex-col gap-4">
      <PageHeader title={parent ? `Thêm phụ lục cho ${parent.contract_no}` : "Thêm hợp đồng"} back={{ href: "/hop-dong", label: "Hợp đồng" }} />
      {!can(me, "contracts.write") ? (
        <Alert>Bạn không có quyền thêm hợp đồng.</Alert>
      ) : (
        <ContractForm
          id={null}
          suppliers={d.suppliers}
          companies={d.companies}
          materials={d.materials}
          parents={d.parents}
          initial={{
            contractNo: "",
            kind: parent ? "appendix" : "framework",
            parentId: parent?.id ?? "",
            supplierId: parent?.supplier_id ?? ncc ?? "",
            signedDate: "",
            validFrom: "",
            validTo: "",
            note: "",
            companyIds: [],
            lines: [emptyContractLine()],
          }}
        />
      )}
    </section>
  );
}
