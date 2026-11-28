import { can, getMe } from "@/lib/data";
import { saveMaterial } from "@/lib/actions/catalog";
import { AdminForm } from "@/components/admin-form";
import { MaterialFields } from "@/components/catalog-fields";
import { Alert, Card, PageHeader } from "@/components/ui";

export const metadata = { title: "Thêm vật tư" };

export default async function NewMaterialPage() {
  const me = await getMe();
  return (
    <section className="flex flex-col gap-4">
      <PageHeader title="Thêm vật tư" back={{ href: "/vat-tu", label: "Vật tư" }} />
      {!can(me, "materials.write") ? (
        <Alert>Chỉ quản trị mới thêm được vật tư.</Alert>
      ) : (
        <Card>
          <AdminForm action={saveMaterial} submitLabel="Thêm vật tư">
            <MaterialFields />
          </AdminForm>
          <p className="mt-3 text-xs text-[var(--muted)]">
            Sau khi thêm, bạn gắn nhà cung cấp và đơn giá ở trang chi tiết vật tư.
          </p>
        </Card>
      )}
    </section>
  );
}
