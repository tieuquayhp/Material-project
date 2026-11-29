import Link from "next/link";
import { notFound } from "next/navigation";
import { supabaseServer } from "@/lib/supabase/server";
import { can, getMe } from "@/lib/data";
import { NoAccess } from "@/components/no-access";
import { formatDate, formatNumber } from "@/lib/format";
import { CONTRACT_SELECT, KIND_LABEL, STATUS_LABEL, type ContractRow } from "@/lib/contracts";
import { CancelContract, ContractFiles, type ContractFile } from "@/components/contract-files";
import { Alert, Card, LinkButton, PageHeader, SectionTitle, StatusBadge, rowLinkCls } from "@/components/ui";

export const metadata = { title: "Hợp đồng NCC" };

type Line = { id: string; line_no: number; unit: string; qty: number | null; note: string; materials: { code: string | null; name: string } | null };

export default async function ContractPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const [me, sb] = await Promise.all([getMe(), supabaseServer()]);
  if (!can(me, "contracts.view")) return <NoAccess what="hợp đồng nhà cung cấp" />;
  const { data } = await sb.from("supplier_contracts_v").select(CONTRACT_SELECT).eq("id", id).maybeSingle();
  if (!data) notFound();
  const c = data as unknown as ContractRow;
  const [lines, comps, files, apps, pos] = await Promise.all([
    sb.from("supplier_contract_lines").select("id, line_no, unit, qty, note, materials(code, name)").eq("contract_id", id).order("line_no"),
    sb.from("supplier_contract_companies").select("companies(code, name)").eq("contract_id", id),
    sb.from("supplier_contract_files").select("id, file_name, mime, size, storage_path, uploaded_at").eq("contract_id", id).order("uploaded_at"),
    sb.from("supplier_contracts_v").select("id, contract_no, status, signed_date").eq("parent_id", id).order("signed_date"),
    sb.from("purchase_orders").select("id, po_no, order_date, status").eq("contract_id", id).order("order_date", { ascending: false }),
  ]);
  const companyNames = ((comps.data ?? []) as unknown as { companies: { name: string } | null }[])
    .map((x) => x.companies?.name)
    .filter(Boolean);
  const canWrite = can(me, "contracts.write") && !c.cancelled_at;
  const info: [string, React.ReactNode][] = [
    ["Loại", KIND_LABEL[c.kind]],
    ...(c.parent_id ? [["Hợp đồng gốc", <Link key="p" className="underline" href={`/hop-dong/${c.parent_id}`}>{c.parent_no}</Link>] as [string, React.ReactNode]] : []),
    ["Nhà cung cấp", <Link key="s" className="underline" href={`/nha-cung-cap/${c.supplier_id}`}>{c.supplier_name}</Link>],
    ["Ngày ký", formatDate(c.signed_date) || "—"],
    ["Hiệu lực", c.valid_from || c.valid_to ? `${formatDate(c.valid_from) || "…"} – ${formatDate(c.valid_to) || "không thời hạn"}` : "—"],
    ["Áp dụng cho", companyNames.length ? companyNames.join(", ") : "Mọi công ty"],
    ["Nguồn", c.source === "ncc_info" ? `Tạo từ ${c.source_ref ?? "ncc_info"} khi nạp tracking` : "Nhập tay"],
    ...(c.note ? [["Ghi chú", c.note] as [string, React.ReactNode]] : []),
    ...(c.cancelled_at ? [["Lý do huỷ", `${c.cancel_reason || "—"} (${formatDate(c.cancelled_at)})`] as [string, React.ReactNode]] : []),
  ];

  return (
    <section className="flex flex-col gap-4">
      <PageHeader title={<span className="num">{c.contract_no}</span>} back={{ href: "/hop-dong", label: "Hợp đồng" }}>
        <StatusBadge status={c.status} label={STATUS_LABEL[c.status]} />
        {canWrite && (
          <>
            <LinkButton href={`/hop-dong/${id}/sua`} icon="pencil">
              Sửa
            </LinkButton>
            {c.kind !== "appendix" && (
              <LinkButton href={`/hop-dong/moi?goc=${id}`} icon="plus">
                Thêm phụ lục
              </LinkButton>
            )}
            <CancelContract contractId={id} contractNo={c.contract_no} />
          </>
        )}
      </PageHeader>
      {c.cancelled_at && <Alert tone="warn">Hợp đồng đã huỷ: không tính khối lượng và không gắn được đơn đặt hàng mới.</Alert>}

      <Card>
        <dl className="grid grid-cols-1 gap-x-6 gap-y-2 text-sm sm:grid-cols-[10rem_1fr]">
          {info.map(([k, v]) => (
            <div key={k} className="contents">
              <dt className="text-[var(--muted)]">{k}</dt>
              <dd>{v}</dd>
            </div>
          ))}
        </dl>
      </Card>

      <Card flush>
        <div className="p-4 pb-0">
          <SectionTitle aside="Không lưu đơn giá">Danh mục vật tư</SectionTitle>
        </div>
        {(lines.data ?? []).length === 0 ? (
          <p className="px-4 pb-4 text-sm text-[var(--muted)]">Chưa có dòng vật tư.</p>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead className="text-left text-xs text-[var(--muted)]">
                <tr className="border-b border-[var(--line)]">
                  <th className="px-4 py-2 font-semibold">TT</th>
                  <th className="px-4 py-2 font-semibold">Vật tư</th>
                  <th className="px-4 py-2 font-semibold">ĐVT</th>
                  <th className="px-4 py-2 text-right font-semibold">Khối lượng</th>
                  <th className="px-4 py-2 font-semibold">Ghi chú</th>
                </tr>
              </thead>
              <tbody>
                {((lines.data ?? []) as unknown as Line[]).map((l, i) => (
                  <tr key={l.id} className="border-b border-[var(--line)] last:border-0">
                    <td className="num px-4 py-2">{i + 1}</td>
                    <td className="px-4 py-2">
                      {l.materials?.code && <span className="num text-[var(--muted)]">{l.materials.code} · </span>}
                      {l.materials?.name}
                    </td>
                    <td className="px-4 py-2">{l.unit}</td>
                    <td className="num px-4 py-2 text-right">{l.qty == null ? "Không giới hạn" : formatNumber(Number(l.qty))}</td>
                    <td className="px-4 py-2">{l.note}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </Card>

      {(apps.data ?? []).length > 0 && (
        <Card>
          <SectionTitle>Phụ lục</SectionTitle>
          <ul className="flex flex-col gap-1">
            {(apps.data ?? []).map((a) => (
              <li key={a.id}>
                <Link href={`/hop-dong/${a.id}`} className={rowLinkCls}>
                  <span className="num flex-1 font-semibold">{a.contract_no}</span>
                  <span className="num text-xs text-[var(--muted)]">{formatDate(a.signed_date)}</span>
                  <StatusBadge status={a.status} label={STATUS_LABEL[a.status as keyof typeof STATUS_LABEL]} />
                </Link>
              </li>
            ))}
          </ul>
        </Card>
      )}

      <ContractFiles contractId={id} items={(files.data ?? []) as ContractFile[]} canWrite={canWrite} />

      <Card>
        <SectionTitle aside={`${(pos.data ?? []).length} đơn`}>Đơn đặt hàng theo hợp đồng</SectionTitle>
        {(pos.data ?? []).length === 0 ? (
          <p className="text-sm text-[var(--muted)]">Chưa có đơn nào gắn với hợp đồng này. Gắn ở form sửa đơn đặt hàng.</p>
        ) : (
          <ul className="flex flex-col gap-1">
            {(pos.data ?? []).map((o) => (
              <li key={o.id}>
                <Link href={`/don-dat-hang/${o.id}`} className={rowLinkCls}>
                  <span className="num flex-1 font-semibold">{o.po_no}</span>
                  <span className="num text-xs text-[var(--muted)]">{formatDate(o.order_date)}</span>
                </Link>
              </li>
            ))}
          </ul>
        )}
      </Card>
    </section>
  );
}
