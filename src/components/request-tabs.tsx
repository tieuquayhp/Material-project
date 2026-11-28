import { can, getMe } from "@/lib/data";
import { supabaseServer } from "@/lib/supabase/server";
import { SubTabs, type NavItem } from "@/components/nav-links";

/** Tab phụ của menu Quản lý vật tư: phiếu đề nghị, đơn đặt hàng, vật tư, nhà cung cấp, hàng chờ duyệt (người duyệt) */
export async function RequestTabs() {
  const me = await getMe();
  const items: NavItem[] = [
    { href: "/phieu", label: "Phiếu đề nghị" },
    { href: "/don-dat-hang", label: "Đơn đặt hàng" },
    { href: "/vat-tu", label: "Vật tư" },
    { href: "/nha-cung-cap", label: "Nhà cung cấp" },
  ];
  if (can(me, "approver")) {
    const { data } = await (await supabaseServer()).rpc("my_pending_requests");
    items.splice(1, 0, {
      href: "/cho-duyet",
      label: "Chờ tôi duyệt",
      badge: Array.isArray(data) ? data.length : 0,
    });
  }
  return <SubTabs label="Mục quản lý vật tư" items={items} />;
}
