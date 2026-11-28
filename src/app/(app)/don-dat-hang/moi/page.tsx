import { can, getMe } from "@/lib/data";
import { loadPoFormData } from "@/lib/po-data";
import { Alert, PageHeader } from "@/components/ui";
import { PoForm } from "@/components/po-form";
import { emptyLine } from "@/lib/po-form-types";

export const metadata = { title: "Lập đơn đặt hàng" };

const today = () => new Date(Date.now() + 7 * 3600e3).toISOString().slice(0, 10);

export default async function NewPoPage({
  searchParams,
}: {
  searchParams: Promise<{ phieu?: string }>;
}) {
  const { phieu } = await searchParams;
  const [me, d] = await Promise.all([getMe(), loadPoFormData(phieu ?? null, null)]);
  const back = d.request
    ? { href: `/phieu/${d.request.id}`, label: `Phiếu ${d.request.no}` }
    : { href: "/don-dat-hang", label: "Đơn đặt hàng" };
  const canWrite =
    can(me, "requester") &&
    (me?.roles.includes("admin") || !d.request || me?.companyId === d.request.companyId);
  const notApproved = d.request && !["approved", "ordered", "delivered"].includes(d.request.status);

  return (
    <section className="flex flex-col gap-4">
      <PageHeader title="Lập đơn đặt hàng" back={back} />
      {!canWrite ? (
        <Alert>Bạn không có quyền lập đơn đặt hàng cho phiếu này.</Alert>
      ) : notApproved ? (
        <Alert>Phiếu chưa được duyệt nên chưa đặt hàng được.</Alert>
      ) : (
        <PoForm
          id={null}
          request={d.request}
          companies={d.companies.filter(
            (c) => me?.roles.includes("admin") || me?.seesAll || c.id === me?.companyId,
          )}
          suppliers={d.suppliers}
          materials={d.materials}
          offers={d.offers}
          initial={{
            poNo: "",
            orderDate: today(),
            expectedDate: "",
            supplierId: "",
            companyId: me?.companyId ?? "",
            note: "",
            // lập từ phiếu: điền sẵn các dòng còn phải đặt
            lines: (d.request?.lines ?? [])
              .filter((l) => l.cap == null || l.cap - l.orderedElsewhere > 0)
              .map((l) => ({
                ...emptyLine(),
                requestLineId: l.id,
                materialId: l.materialId,
                name: l.name,
                unit: l.unit,
                qty: l.cap != null ? String(l.cap - l.orderedElsewhere) : "",
              })),
          }}
        />
      )}
    </section>
  );
}
