import { can, getMe } from "@/lib/data";
import { saveSupplier } from "@/lib/actions/catalog";
import { AdminForm } from "@/components/admin-form";
import { SupplierFields } from "@/components/catalog-fields";
import { Alert, Card, PageHeader } from "@/components/ui";

export const metadata = { title: "Thêm nhà cung cấp" };

export default async function NewSupplierPage() {
  const me = await getMe();
  return (
    <section className="flex flex-col gap-4">
      <PageHeader
        title="Thêm nhà cung cấp"
        back={{ href: "/nha-cung-cap", label: "Nhà cung cấp" }}
      />
      {!can(me, "materials.write") ? (
        <Alert>Chỉ quản trị mới thêm được nhà cung cấp.</Alert>
      ) : (
        <Card>
          <AdminForm action={saveSupplier} submitLabel="Thêm nhà cung cấp">
            <SupplierFields />
          </AdminForm>
          <p className="mt-3 text-xs text-[var(--muted)]">
            Sau khi thêm, bạn nhập bảng giá vật tư ở trang chi tiết nhà cung cấp.
          </p>
        </Card>
      )}
    </section>
  );
}
