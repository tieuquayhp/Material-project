import { notFound, redirect } from "next/navigation";
import { getCatalog, getMe } from "@/lib/data";
import { getSuppliers, loadGatePass } from "@/lib/gate-pass-data";
import { vi } from "@/lib/i18n/vi";
import { GatePassForm } from "@/components/gate-pass-form";
import { Alert, PageHeader } from "@/components/ui";
import { toValues } from "../../to-values";

export default async function EditGatePassPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const [me, catalog, suppliers, g] = await Promise.all([getMe(), getCatalog(), getSuppliers(), loadGatePass(id)]);
  if (!me) redirect("/dang-nhap");
  if (!g) notFound();
  const back = { href: `/thu-tuc/giay-vao-cong/${id}`, label: g.pass_no };
  if (g.status !== "draft" && g.status !== "rejected")
    return (
      <section className="flex flex-col gap-4">
        <PageHeader title={`Sửa ${g.pass_no}`} back={back} />
        <Alert>{vi.errors.GP_NOT_EDITABLE}</Alert>
      </section>
    );
  return (
    <section className="flex flex-col gap-4">
      <PageHeader title={`Sửa ${g.pass_no}`} back={back} />
      {g.status === "rejected" && (
        <Alert tone="warn">Giấy bị trả lại{g.decision_note ? `: ${g.decision_note}` : ""}. Lưu xong giấy về Nháp để gửi duyệt lại.</Alert>
      )}
      <GatePassForm
        id={id}
        initial={toValues(g)}
        companies={catalog.companies}
        suppliers={suppliers}
        canPickCompany={me.roles.includes("admin")}
      />
    </section>
  );
}
