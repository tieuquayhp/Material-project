import { redirect } from "next/navigation";
import { allCompanies, can, getCatalog, getMe } from "@/lib/data";
import { companyOptions, getSuppliers, lastGatePass, loadGatePass } from "@/lib/gate-pass-data";
import { GatePassForm } from "@/components/gate-pass-form";
import { Alert, PageHeader } from "@/components/ui";
import { newValues, toValues } from "../to-values";

type SP = Promise<Record<string, string | undefined>>;

export default async function NewGatePassPage({ searchParams }: { searchParams: SP }) {
  const sp = await searchParams;
  const [me, catalog, suppliers, companies] = await Promise.all([getMe(), getCatalog(), getSuppliers(), companyOptions()]);
  if (!me) redirect("/dang-nhap");
  if (!can(me, "gate.write"))
    return <Alert>Tài khoản của bạn chưa có quyền lập giấy. Hãy liên hệ quản trị.</Alert>;
  const isAdmin = allCompanies(me);
  if (!isAdmin && !me.companyId)
    return <Alert>Tài khoản chưa được gán vào công ty. Hãy liên hệ quản trị.</Alert>;
  const today = new Date(Date.now() + 7 * 3600e3).toISOString().slice(0, 10);
  // "Lập lại từ giấy này": chép vật tư, xe, người yêu cầu của giấy cũ
  const src = sp.tu ? await loadGatePass(sp.tu) : null;
  const initial = src
    ? { ...toValues(src, { copy: true, today }), companyId: isAdmin ? src.company_id : (me.companyId ?? "") }
    : newValues(me, await lastGatePass(me.companyId), today);
  return (
    <section className="flex flex-col gap-4">
      <PageHeader
        title={src ? `Lập giấy vào cổng từ ${src.pass_no}` : "Lập giấy vào cổng"}
        back={{ href: "/thu-tuc/giay-vao-cong", label: "Giấy vào cổng" }}
      />
      <GatePassForm
        id={null}
        initial={initial}
        companies={companies}
        suppliers={suppliers}
        materials={catalog.materials}
        canPickCompany={isAdmin}
      />
    </section>
  );
}
