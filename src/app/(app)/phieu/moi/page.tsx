import { redirect } from "next/navigation";
import { allCompanies, can, getCatalog, getMe } from "@/lib/data";
import { RequestForm } from "@/components/request-form/request-form";
import { defaultOption } from "@/components/request-form/delivery";
import { emptyLine } from "@/components/request-form/defaults";
import { Alert, PageHeader } from "@/components/ui";

export default async function NewRequestPage() {
  const [me, catalog] = await Promise.all([getMe(), getCatalog()]);
  if (!me) redirect("/dang-nhap");
  if (!can(me, "requests.write"))
    return <Alert>Tài khoản của bạn chưa có quyền lập phiếu. Hãy liên hệ quản trị.</Alert>;
  const lock = !allCompanies(me);
  if (lock && !me.companyId)
    return <Alert>Tài khoản chưa được gán vào công ty đề nghị. Hãy liên hệ quản trị.</Alert>;
  const company = catalog.companies.find((c) => c.id === me.companyId);
  const today = new Date(Date.now() + 7 * 3600e3).toISOString().slice(0, 10);
  return (
    <section className="flex flex-col gap-4">
      <PageHeader title="Lập phiếu đề nghị" back={{ href: "/phieu", label: "Danh sách phiếu" }} />
      <RequestForm
        catalog={catalog}
        lockCompany={lock}
        initial={{
          formType: "other",
          companyId: me.companyId ?? "",
          requestDate: today,
          roundLabel: "",
          workItemId: "",
          requesterName: me.fullName,
          requesterPosition: me.position,
          deliveryPlace: defaultOption(catalog, "place", me.companyId ?? ""),
          receiverName: defaultOption(catalog, "receiver", me.companyId ?? ""),
          debitCompanyText: company?.name ?? "",
          expectedDate: "",
          note: "",
          lines: [emptyLine(false)],
        }}
      />
    </section>
  );
}
