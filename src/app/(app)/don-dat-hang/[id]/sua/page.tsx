import { notFound } from "next/navigation";
import { can, getMe } from "@/lib/data";
import { supabaseServer } from "@/lib/supabase/server";
import { PO_SELECT, loadPoFormData, type PoRow } from "@/lib/po-data";
import { Alert, PageHeader } from "@/components/ui";
import { PoForm } from "@/components/po-form";
import { emptyLine } from "@/lib/po-form-types";

export const metadata = { title: "Sửa đơn đặt hàng" };

export default async function EditPoPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const sb = await supabaseServer();
  const { data } = await sb.from("purchase_orders").select(PO_SELECT).eq("id", id).single();
  if (!data) notFound();
  const o = data as unknown as PoRow;
  const [me, d] = await Promise.all([getMe(), loadPoFormData(o.request_id, o.id)]);
  const canWrite =
    can(me, "requester") && (me?.roles.includes("admin") || me?.companyId === o.company_id);

  return (
    <section className="flex flex-col gap-4">
      <PageHeader
        title={`Sửa đơn ${o.po_no}`}
        back={{ href: `/don-dat-hang/${o.id}`, label: `Đơn ${o.po_no}` }}
      />
      {!canWrite ? (
        <Alert>Bạn không có quyền sửa đơn này.</Alert>
      ) : o.status === "cancelled" ? (
        <Alert>Đơn đã huỷ nên không sửa được.</Alert>
      ) : (
        <PoForm
          id={o.id}
          request={d.request}
          companies={d.companies}
          suppliers={d.suppliers}
          materials={d.materials}
          offers={d.offers}
          prices={d.prices}
          initial={{
            poNo: o.po_no,
            orderDate: o.order_date,
            expectedDate: o.expected_date ?? "",
            supplierId: o.supplier_id,
            companyId: o.company_id,
            note: o.note,
            lines: [...o.purchase_order_lines]
              .sort((a, b) => a.line_no - b.line_no)
              .map((l) => ({
                ...emptyLine(),
                requestLineId: l.request_line_id,
                materialId: l.material_id,
                name: l.name,
                unit: l.unit,
                qty: String(l.qty_ordered),
                price: l.unit_price != null ? String(l.unit_price) : "",
                note: l.note,
              })),
          }}
        />
      )}
    </section>
  );
}
