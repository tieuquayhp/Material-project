import { supabaseServer } from "@/lib/supabase/server";
import { can, getMe } from "@/lib/data";
import { FILE_COLS, type DossierFile, type DossierRow } from "@/lib/payment-dossiers";
import { NoAccess } from "@/components/no-access";
import { PaymentDossierBoard } from "@/components/payment-dossier-board";
import { Alert, PageHeader } from "@/components/ui";

export const metadata = { title: "Hồ sơ thanh toán" };

export default async function PaymentDossiersPage() {
  const me = await getMe();
  const canWrite = can(me, "payments.write");
  if (!can(me, "payments.view") && !canWrite) return <NoAccess what="hồ sơ thanh toán" />;
  const sb = await supabaseServer();
  const [dos, files, sup] = await Promise.all([
    sb.from("payment_dossiers").select("id, supplier_id, dot").limit(5000),
    sb.from("payment_dossier_files").select(FILE_COLS).is("deleted_at", null).order("uploaded_at").limit(20000),
    sb.from("suppliers").select("id, name").eq("is_active", true).order("name"),
  ]);
  const suppliers = (sup.data ?? []) as { id: string; name: string }[];
  // nhà cung cấp đã ngừng dùng vẫn hiện tên ở hồ sơ cũ
  const names = new Map(suppliers.map((s) => [s.id, s.name]));
  const missing = ((dos.data ?? []) as { supplier_id: string }[]).map((d) => d.supplier_id).filter((id) => !names.has(id));
  if (missing.length) {
    const { data } = await sb.from("suppliers").select("id, name").in("id", Array.from(new Set(missing)));
    for (const s of (data ?? []) as { id: string; name: string }[]) names.set(s.id, s.name);
  }
  const byDossier = new Map<string, DossierFile[]>();
  for (const f of (files.data ?? []) as unknown as DossierFile[]) byDossier.set(f.dossier_id, [...(byDossier.get(f.dossier_id) ?? []), f]);
  const rows: DossierRow[] = ((dos.data ?? []) as { id: string; supplier_id: string; dot: string }[]).map((d) => ({
    id: d.id,
    supplierId: d.supplier_id,
    supplierName: names.get(d.supplier_id) ?? "(không rõ nhà cung cấp)",
    dot: d.dot,
    files: byDossier.get(d.id) ?? [],
  }));

  return (
    <section className="flex flex-col gap-4">
      <PageHeader title="Hồ sơ thanh toán" />
      {(dos.error || files.error) && <Alert>Không tải được danh sách hồ sơ thanh toán.</Alert>}
      <PaymentDossierBoard rows={rows} suppliers={suppliers} canWrite={canWrite} />
    </section>
  );
}
