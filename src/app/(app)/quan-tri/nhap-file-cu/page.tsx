import { AdminShell } from "../admin-guard";
import { LegacyFilesImport } from "@/components/legacy-files-import";
import { Card } from "@/components/ui";

export default function LegacyFilesPage() {
  return (
    <AdminShell title="Nhập file đính kèm cũ">
      <Card className="flex flex-col gap-2 text-sm">
        <p>
          Nhập các file đã tải lên trang web cũ (artifact “Quản lý thanh toán, phiếu đề nghị & kho
          Long Phú”) vào hồ sơ đính kèm của phiếu tương ứng.
        </p>
        <ol className="list-decimal space-y-1 pl-5 text-[var(--muted)]">
          <li>
            Mở trang web cũ, vào mục Phiếu đề nghị, bấm{" "}
            <b className="text-[var(--fg)]">Tải file đính kèm (.zip)</b>.
          </li>
          <li>
            Chọn file .zip vừa tải ở ô bên dưới. File đã nhập rồi sẽ được bỏ qua, nên chạy lại nhiều
            lần vẫn an toàn.
          </li>
        </ol>
      </Card>
      <LegacyFilesImport />
    </AdminShell>
  );
}
