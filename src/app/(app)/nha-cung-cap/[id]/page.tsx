import Link from "next/link";
import { notFound } from "next/navigation";
import { can, getMe } from "@/lib/data";
import { NoAccess } from "@/components/no-access";
import { supabaseServer } from "@/lib/supabase/server";
import { formatDate, formatNumber } from "@/lib/format";
import { deleteSupplier, saveSupplier } from "@/lib/actions/catalog";
import { AdminForm } from "@/components/admin-form";
import { SUPPLIER_SELECT, SupplierFields, type SupplierRow } from "@/components/catalog-fields";
import { ConfirmDelete } from "@/components/confirm-delete";
import { OfferEditor } from "@/components/offer-editor";
import { PoStatusBadge } from "@/components/po-status";
import { SupplierSupply } from "@/components/supplier-supply";
import { Card, LinkButton, PageHeader, SectionTitle, StatusBadge, rowLinkCls } from "@/components/ui";
import { KIND_LABEL, STATUS_LABEL, type ContractKind, type ContractStatus } from "@/lib/contracts";

export const metadata = { title: "Nhà cung cấp" };

type Offer = {
  id: string;
  unit_price: number | null;
  vat_rate: number | null;
  note: string | null;
  materials: { id: string; code: string | null; name: string; unit: string } | null;
};
type Po = {
  id: string;
  po_no: string;
  order_date: string;
  status: "open" | "received" | "cancelled";
  companies: { name: string } | null;
};

export default async function SupplierDetailPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const sb = await supabaseServer();
  const [me, { data }, { data: offers }, { data: mats }, { data: pos }] = await Promise.all([
    getMe(),
    sb.from("suppliers").select(SUPPLIER_SELECT).eq("id", id).maybeSingle(),
    sb
      .from("supplier_materials")
      .select("id, unit_price, vat_rate, note, materials(id, code, name, unit)")
      .eq("supplier_id", id)
      .limit(5000),
    sb.from("materials").select("id, name, unit").eq("is_active", true).order("name").limit(5000),
    sb
      .from("purchase_orders")
      .select("id, po_no, order_date, status, companies(name)")
      .eq("supplier_id", id)
      .order("order_date", { ascending: false })
      .limit(20),
  ]);
  if (!data) notFound();
  const s = data as unknown as SupplierRow;
  // hợp đồng của NCC (thay cho ô "Số hợp đồng nguyên tắc" cũ khi người dùng xem được hợp đồng)
  const showContracts = can(me, "contracts.view");
  const cRes = showContracts
    ? await sb.from("supplier_contracts_v").select("id, contract_no, kind, status, valid_to").eq("supplier_id", id).order("signed_date", { ascending: false, nullsFirst: false })
    : null;
  const contracts = cRes && !cRes.error ? ((cRes.data ?? []) as unknown as { id: string; contract_no: string; kind: ContractKind; status: ContractStatus; valid_to: string | null }[]) : null;
  const admin = can(me, "materials.write");
  const orders = (pos ?? []) as unknown as Po[];
  const rows = ((offers ?? []) as unknown as Offer[])
    .map((o) => ({
      id: o.id,
      otherId: o.materials?.id ?? "",
      otherName: o.materials?.name ?? "",
      otherSub: [o.materials?.unit, o.materials?.code].filter(Boolean).join(" · "),
      unitPrice: o.unit_price,
      vatRate: o.vat_rate,
      note: o.note ?? "",
    }))
    .sort((a, b) => a.otherName.localeCompare(b.otherName, "vi"));

  const info: [string, string][] = [
    ["Mã", s.code ?? ""],
    ["Mã số thuế", s.tax_code ?? ""],
    ["Số hợp đồng nguyên tắc", contracts ? "" : s.contract_no],
    ["Người liên hệ", s.contact_name],
    ["Điện thoại", s.phone],
    ["Email", s.email],
    ["Địa chỉ", s.address],
    ["Tài khoản ngân hàng", s.bank_account],
    ["Ghi chú", s.note],
  ];

  if (!can(me, "materials.view")) return <NoAccess what="danh mục nhà cung cấp" />;
  return (
    <section className="flex flex-col gap-4">
      <PageHeader title={s.name} back={{ href: "/nha-cung-cap", label: "Nhà cung cấp" }}>
        {!s.is_active && (
          <span className="rounded-full bg-[var(--surface-2)] px-2.5 py-1 text-xs font-semibold text-[var(--muted)]">
            Ngừng dùng
          </span>
        )}
        <LinkButton href={`/don-dat-hang?ncc=${s.id}`} icon="file">
          Đơn của NCC
        </LinkButton>
      </PageHeader>

      <div className="grid grid-cols-1 gap-4 lg:grid-cols-3">
        <div className="flex flex-col gap-4 lg:col-span-1">
          <Card>
            <SectionTitle>Thông tin</SectionTitle>
            {info.some(([, v]) => v) ? (
              <dl className="grid grid-cols-1 gap-y-3 text-sm">
                {info
                  .filter(([, v]) => v)
                  .map(([k, v]) => (
                    <div key={k}>
                      <dt className="text-xs text-[var(--muted)]">{k}</dt>
                      <dd className="mt-0.5 font-medium break-words">
                        {k === "Điện thoại" ? (
                          <a
                            href={`tel:${v.replace(/\s/g, "")}`}
                            className="num text-[var(--link)]"
                          >
                            {v}
                          </a>
                        ) : k === "Email" ? (
                          <a href={`mailto:${v}`} className="text-[var(--link)]">
                            {v}
                          </a>
                        ) : (
                          v
                        )}
                      </dd>
                    </div>
                  ))}
              </dl>
            ) : (
              <p className="text-sm text-[var(--muted)]">Chưa có thông tin liên hệ.</p>
            )}
          </Card>
          {contracts && (
            <Card>
              <SectionTitle aside={can(me, "contracts.write") ? <Link className="text-[var(--link)]" href={`/hop-dong/moi?ncc=${s.id}`}>Thêm</Link> : undefined}>
                Hợp đồng
              </SectionTitle>
              {contracts.length === 0 ? (
                <p className="text-sm text-[var(--muted)]">{s.contract_no ? `Chưa tạo hợp đồng (số HĐNT ghi ở NCC: ${s.contract_no}).` : "Chưa có hợp đồng."}</p>
              ) : (
                <ul className="flex flex-col gap-1">
                  {contracts.map((c) => (
                    <li key={c.id}>
                      <Link href={`/hop-dong/${c.id}`} className={rowLinkCls}>
                        <span className="flex min-w-0 flex-1 flex-col">
                          <span className="num truncate font-semibold">{c.contract_no}</span>
                          <span className="text-xs text-[var(--muted)]">
                            {KIND_LABEL[c.kind]}
                            {c.valid_to ? ` · đến ${formatDate(c.valid_to)}` : ""}
                          </span>
                        </span>
                        <StatusBadge status={c.status} label={STATUS_LABEL[c.status]} />
                      </Link>
                    </li>
                  ))}
                </ul>
              )}
            </Card>
          )}
          <Card flush>
            <div className="border-b border-[var(--line)] px-4 py-3">
              <h2 className="text-base font-semibold">Đơn đặt hàng gần đây</h2>
            </div>
            {orders.length === 0 ? (
              <p className="px-4 py-6 text-center text-sm text-[var(--muted)]">Chưa có đơn nào.</p>
            ) : (
              <ul className="divide-y divide-[var(--line)]">
                {orders.map((o) => (
                  <li key={o.id}>
                    <Link
                      href={`/don-dat-hang/${o.id}`}
                      className="flex items-center justify-between gap-2 px-4 py-2.5 text-sm hover:bg-[var(--surface-2)]"
                    >
                      <span className="min-w-0">
                        <b className="num">{o.po_no}</b>
                        <span className="block truncate text-xs text-[var(--muted)]">
                          {formatDate(o.order_date)} · {o.companies?.name}
                        </span>
                      </span>
                      <PoStatusBadge status={o.status} />
                    </Link>
                  </li>
                ))}
              </ul>
            )}
          </Card>
        </div>
        <Card flush className="lg:col-span-2">
          <div className="flex items-center justify-between gap-2 border-b border-[var(--line)] px-4 py-3">
            <h2 className="text-base font-semibold">Bảng giá vật tư</h2>
            <span className="num text-xs text-[var(--muted)]">
              {formatNumber(rows.length)} vật tư
            </span>
          </div>
          <OfferEditor
            side="supplier"
            ownerId={s.id}
            canEdit={admin}
            rows={rows}
            options={(mats ?? []).map((m) => ({ id: m.id, name: m.name, sub: m.unit }))}
          />
        </Card>
      </div>

      {can(me, "volume.view") && <SupplierSupply supplierId={s.id} />}

      {admin && (
        <Card>
          <SectionTitle>Sửa nhà cung cấp</SectionTitle>
          <AdminForm action={saveSupplier}>
            <SupplierFields s={s} />
          </AdminForm>
          <div className="mt-4 border-t border-[var(--line)] pt-4">
            <ConfirmDelete
              action={deleteSupplier.bind(null, s.id)}
              label="Xoá nhà cung cấp"
              confirm={`Xoá “${s.name}”? Bảng giá của NCC sẽ bị xoá theo. NCC đã có đơn đặt hàng thì không xoá được, hãy bỏ chọn Đang dùng.`}
              redirectTo="/nha-cung-cap"
            />
          </div>
        </Card>
      )}
    </section>
  );
}
