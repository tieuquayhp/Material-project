import { redirect } from "next/navigation";
import { can, getCatalog, getMe } from "@/lib/data";
import { getSuppliers, loadGatePass } from "@/lib/gate-pass-data";
import { emptyPerson } from "@/lib/gate-pass-types";
import { GatePassForm } from "@/components/gate-pass-form";
import { Alert, PageHeader } from "@/components/ui";
import { toValues } from "../to-values";

type SP = Promise<Record<string, string | undefined>>;

export default async function NewGatePassPage({ searchParams }: { searchParams: SP }) {
  const sp = await searchParams;
  const [me, catalog, suppliers] = await Promise.all([getMe(), getCatalog(), getSuppliers()]);
  if (!me) redirect("/dang-nhap");
  if (!can(me, "requester"))
    return <Alert>Tài khoản của bạn chưa có quyền lập giấy. Hãy liên hệ quản trị.</Alert>;
  const isAdmin = me.roles.includes("admin");
  if (!isAdmin && !me.companyId)
    return <Alert>Tài khoản chưa được gán vào công ty. Hãy liên hệ quản trị.</Alert>;
  const today = new Date(Date.now() + 7 * 3600e3).toISOString().slice(0, 10);
  // "Lập lại từ giấy này": chép người, xe, nội dung của giấy cũ
  const src = sp.tu ? await loadGatePass(sp.tu) : null;
  const initial = src
    ? { ...toValues(src, { copy: true, today }), companyId: isAdmin ? src.company_id : (me.companyId ?? "") }
    : {
        passNo: "",
        companyId: me.companyId ?? "",
        purpose: "delivery" as const,
        supplierId: "",
        content: "",
        workArea: "",
        gate: "",
        validFrom: today,
        validTo: today,
        contactName: me.fullName,
        contactPhone: "",
        note: "",
        people: [emptyPerson()],
        vehicles: [],
      };
  return (
    <section className="flex flex-col gap-4">
      <PageHeader
        title={src ? `Lập giấy vào cổng từ ${src.pass_no}` : "Lập giấy vào cổng"}
        back={{ href: "/thu-tuc/giay-vao-cong", label: "Giấy vào cổng" }}
      />
      <GatePassForm
        id={null}
        initial={initial}
        companies={catalog.companies}
        suppliers={suppliers}
        canPickCompany={isAdmin}
      />
    </section>
  );
}
