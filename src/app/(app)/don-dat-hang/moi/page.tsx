import { allCompanies, can, getMe } from "@/lib/data";
import { supabaseServer } from "@/lib/supabase/server";
import { PO_SELECT, loadPoFormData, type PoRow } from "@/lib/po-data";
import { Alert, PageHeader } from "@/components/ui";
import { PoForm } from "@/components/po-form";
import { loadPoContracts } from "@/lib/contract-data";
import { emptyLine, type PoFormLine } from "@/lib/po-form-types";

export const metadata = { title: "Lập đơn đặt hàng" };

const today = () => new Date(Date.now() + 7 * 3600e3).toISOString().slice(0, 10);

export default async function NewPoPage({
  searchParams,
}: {
  searchParams: Promise<{ phieu?: string; copy?: string }>;
}) {
  const { phieu, copy } = await searchParams;
  // sao chép đơn cũ: lấy NCC, công ty và các dòng vật tư, phiếu gốc giữ nguyên nếu còn đặt được
  let src: PoRow | null = null;
  if (copy) {
    const { data } = await (
      await supabaseServer()
    )
      .from("purchase_orders")
      .select(PO_SELECT)
      .eq("id", copy)
      .maybeSingle();
    src = (data as unknown as PoRow) ?? null;
  }
  const requestId = phieu ?? src?.request_id ?? null;
  const [me, d] = await Promise.all([getMe(), loadPoFormData(requestId, null)]);
  const contracts = can(me, "contracts.view") ? await loadPoContracts() : null;
  const back = src
    ? { href: `/don-dat-hang/${src.id}`, label: `Đơn ${src.po_no}` }
    : d.request
      ? { href: `/phieu/${d.request.id}`, label: `Phiếu ${d.request.no}` }
      : { href: "/don-dat-hang", label: "Đơn đặt hàng" };
  const canWrite =
    can(me, "po.write") &&
    (allCompanies(me) || !d.request || me?.companyId === d.request.companyId);
  const notApproved = d.request && !["approved", "ordered", "delivered"].includes(d.request.status);

  const lines: PoFormLine[] = src
    ? [...src.purchase_order_lines]
        .sort((a, b) => a.line_no - b.line_no)
        .map((l) => ({
          ...emptyLine(),
          requestLineId: d.request ? l.request_line_id : null,
          materialId: l.material_id,
          name: l.name,
          unit: l.unit,
          qty: String(l.qty_ordered),
          price: l.unit_price != null ? String(l.unit_price) : "",
          note: l.note,
        }))
    : // lập từ phiếu: điền sẵn các dòng còn phải đặt
      (d.request?.lines ?? [])
        .filter((l) => l.cap == null || l.cap - l.orderedElsewhere > 0)
        .map((l) => ({
          ...emptyLine(),
          requestLineId: l.id,
          materialId: l.materialId,
          name: l.name,
          unit: l.unit,
          qty: l.cap != null ? String(l.cap - l.orderedElsewhere) : "",
        }));

  return (
    <section className="flex flex-col gap-4">
      <PageHeader title={src ? `Sao chép đơn ${src.po_no}` : "Lập đơn đặt hàng"} back={back} />
      {!canWrite ? (
        <Alert>Bạn không có quyền lập đơn đặt hàng cho phiếu này.</Alert>
      ) : notApproved ? (
        <Alert>Phiếu chưa được duyệt nên chưa đặt hàng được.</Alert>
      ) : (
        <PoForm
          id={null}
          request={d.request}
          companies={d.companies.filter(
            (c) => allCompanies(me) || me?.seesAll || c.id === me?.companyId,
          )}
          suppliers={d.suppliers}
          materials={d.materials}
          offers={d.offers}
          prices={d.prices}
          contracts={contracts ?? undefined}
          initial={{
            poNo: "",
            orderDate: today(),
            expectedDate: "",
            supplierId: src?.supplier_id ?? "",
            companyId: src?.company_id ?? me?.companyId ?? "",
            note: src?.note ?? "",
            lines,
          }}
        />
      )}
    </section>
  );
}
