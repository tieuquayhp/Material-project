import { redirect } from "next/navigation";
// danh mục vật tư đã chuyển sang menu Quản lý vật tư
export default function OldMaterialsAdmin() {
  redirect("/vat-tu");
}
