import { can, getMe, getPendingCount } from "@/lib/data";
import { SubTabs, type NavItem } from "@/components/nav-links";

/** Tab phụ của menu Quản lý vật tư: phiếu đề nghị, đơn đặt hàng, vật tư, nhà cung cấp, hàng chờ duyệt (người duyệt).
 *  Chỉ hiện tab người dùng có quyền xem. */
export async function RequestTabs() {
  const me = await getMe();
  const items: NavItem[] = [
    ...(can(me, "requests.view") ? [{ href: "/phieu", label: "Phiếu đề nghị" }] : []),
    ...(can(me, "po.view") ? [{ href: "/don-dat-hang", label: "Đơn đặt hàng" }] : []),
    ...(can(me, "contracts.view") ? [{ href: "/hop-dong", label: "Hợp đồng" }] : []),
    ...(can(me, "materials.view")
      ? [
          { href: "/vat-tu", label: "Vật tư" },
          { href: "/nha-cung-cap", label: "Nhà cung cấp" },
        ]
      : []),
  ];
  if (can(me, "requests.approve")) {
    const pending = await getPendingCount();
    items.splice(can(me, "requests.view") ? 1 : 0, 0, {
      href: "/cho-duyet",
      label: "Chờ tôi duyệt",
      badge: pending,
    });
  }
  if (can(me, "requests.number")) {
    items.splice(1, 0, { href: "/cho-vao-so", label: "Chờ vào số" });
  }
  return <SubTabs label="Mục quản lý vật tư" items={items} />;
}
