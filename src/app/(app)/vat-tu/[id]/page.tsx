import Link from "next/link";
import { notFound } from "next/navigation";
import { can, getMe } from "@/lib/data";
import { NoAccess } from "@/components/no-access";
import { supabaseServer } from "@/lib/supabase/server";
import { formatDate, formatNumber } from "@/lib/format";
import { deleteMaterial, saveMaterial } from "@/lib/actions/catalog";
import { AdminForm } from "@/components/admin-form";
import { MaterialFields, type MaterialRow } from "@/components/catalog-fields";
import { ConfirmDelete } from "@/components/confirm-delete";
import { OfferEditor } from "@/components/offer-editor";
import { Card, PageHeader, SectionTitle } from "@/components/ui";

export const metadata = { title: "Vật tư" };

type Offer = {
  id: string;
  unit_price: number | null;
  vat_rate: number | null;
  note: string | null;
  suppliers: { id: string; code: string | null; name: string } | null;
};
type PoLine = {
  id: string;
  qty_ordered: number;
  unit: string;
  unit_price: number | null;
  purchase_orders: {
    id: string;
    po_no: string;
    order_date: string;
    status: string;
    suppliers: { name: string } | null;
  } | null;
};

export default async function MaterialDetailPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const sb = await supabaseServer();
  const [me, { data }, { data: sups }, { data: used }] = await Promise.all([
    getMe(),
    sb
      .from("materials")
      .select(
        "id, code, name, unit, group, is_steel, steel_length_m, steel_unit_weight, qty_owner_contract, is_active, aliases, note, supplier_materials(id, unit_price, vat_rate, note, suppliers(id, code, name))",
      )
      .eq("id", id)
      .maybeSingle(),
    sb.from("suppliers").select("id, code, name").eq("is_active", true).order("name"),
    sb
      .from("purchase_order_lines")
      .select(
        "id, qty_ordered, unit, unit_price, purchase_orders!inner(id, po_no, order_date, status, suppliers(name))",
      )
      .eq("material_id", id)
      .limit(200),
  ]);
  if (!data) notFound();
  const m = data as unknown as MaterialRow & { supplier_materials: Offer[] };
  const admin = can(me, "materials.write");
  const lines = ((used ?? []) as unknown as PoLine[])
    .sort((a, b) =>
      (b.purchase_orders?.order_date ?? "").localeCompare(a.purchase_orders?.order_date ?? ""),
    )
    .slice(0, 10);

  const info: [string, string][] = [
    ["Đơn vị tính", m.unit],
    ["Mã", m.code ?? ""],
    ["Nhóm", m.group ?? ""],
    [
      "Quy cách thép",
      m.is_steel ? `${m.steel_length_m ?? "?"} m/cây × ${m.steel_unit_weight ?? "?"} kg/m` : "",
    ],
    ["Tên gọi khác", m.aliases.join("; ")],
    ["Ghi chú", m.note ?? ""],
  ];

  if (!can(me, "materials.view")) return <NoAccess what="danh mục vật tư" />;
  return (
    <section className="flex flex-col gap-4">
      <PageHeader title={m.name} back={{ href: "/vat-tu", label: "Vật tư" }}>
        {!m.is_active && (
          <span className="rounded-full bg-[var(--surface-2)] px-2.5 py-1 text-xs font-semibold text-[var(--muted)]">
            Ngừng dùng
          </span>
        )}
      </PageHeader>

      <div className="grid grid-cols-1 gap-4 lg:grid-cols-3">
        <Card className="lg:col-span-1">
          <SectionTitle>Thông tin</SectionTitle>
          <dl className="grid grid-cols-1 gap-y-3 text-sm">
            {info
              .filter(([, v]) => v)
              .map(([k, v]) => (
                <div key={k}>
                  <dt className="text-xs text-[var(--muted)]">{k}</dt>
                  <dd className="mt-0.5 font-medium break-words">{v}</dd>
                </div>
              ))}
          </dl>
        </Card>
        <Card flush className="lg:col-span-2">
          <div className="flex items-center justify-between gap-2 border-b border-[var(--line)] px-4 py-3">
            <h2 className="text-base font-semibold">Nhà cung cấp và đơn giá</h2>
            <span className="num text-xs text-[var(--muted)]">
              {formatNumber(m.supplier_materials.length)} NCC
            </span>
          </div>
          <OfferEditor
            side="material"
            ownerId={m.id}
            canEdit={admin}
            rows={m.supplier_materials
              .map((o) => ({
                id: o.id,
                otherId: o.suppliers?.id ?? "",
                otherName: o.suppliers?.name ?? "",
                otherSub: o.suppliers?.code ?? "",
                unitPrice: o.unit_price,
                vatRate: o.vat_rate,
                note: o.note ?? "",
              }))
              .sort((a, b) => a.otherName.localeCompare(b.otherName, "vi"))}
            options={(sups ?? []).map((s) => ({ id: s.id, name: s.name, sub: s.code ?? "" }))}
          />
        </Card>
      </div>

      {lines.length > 0 && (
        <Card flush>
          <div className="border-b border-[var(--line)] px-4 py-3">
            <h2 className="text-base font-semibold">Đơn đặt hàng gần đây</h2>
          </div>
          <ul className="divide-y divide-[var(--line)]">
            {lines.map((l) => (
              <li key={l.id}>
                <Link
                  href={`/don-dat-hang/${l.purchase_orders?.id}`}
                  className="flex flex-wrap items-center justify-between gap-2 px-4 py-2.5 text-sm hover:bg-[var(--surface-2)]"
                >
                  <span className="min-w-0">
                    <b className="num">{l.purchase_orders?.po_no}</b>{" "}
                    <span className="text-[var(--muted)]">
                      · {l.purchase_orders?.suppliers?.name} ·{" "}
                      {formatDate(l.purchase_orders?.order_date ?? null)}
                      {l.purchase_orders?.status === "cancelled" ? " · đã huỷ" : ""}
                    </span>
                  </span>
                  <span className="num font-semibold">
                    {formatNumber(l.qty_ordered)} {l.unit}
                  </span>
                </Link>
              </li>
            ))}
          </ul>
        </Card>
      )}

      {admin && (
        <Card>
          <SectionTitle>Sửa vật tư</SectionTitle>
          <AdminForm action={saveMaterial}>
            <MaterialFields m={m} />
          </AdminForm>
          <div className="mt-4 border-t border-[var(--line)] pt-4">
            <ConfirmDelete
              action={deleteMaterial.bind(null, m.id)}
              label="Xoá vật tư"
              confirm={`Xoá “${m.name}” khỏi danh mục? Vật tư đã có trong phiếu hoặc đơn thì không xoá được, hãy bỏ chọn Đang dùng.`}
              redirectTo="/vat-tu"
            />
          </div>
        </Card>
      )}
    </section>
  );
}
