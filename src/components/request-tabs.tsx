import { can, getMe } from "@/lib/data";
import { supabaseServer } from "@/lib/supabase/server";
import { SubTabs, type NavItem } from "@/components/nav-links";

/** Tab phụ trong mục Phiếu đề nghị: danh sách phiếu, đơn đặt hàng, hàng chờ duyệt (chỉ người duyệt) */
export async function RequestTabs() {
  const me = await getMe();
  const items: NavItem[] = [
    { href: "/phieu", label: "Danh sách phiếu" },
    { href: "/don-dat-hang", label: "Đơn đặt hàng" },
  ];
  if (can(me, "approver")) {
    const { data } = await (await supabaseServer()).rpc("my_pending_requests");
    items.push({
      href: "/cho-duyet",
      label: "Chờ tôi duyệt",
      badge: Array.isArray(data) ? data.length : 0,
    });
  }
  return <SubTabs label="Mục phiếu đề nghị" items={items} />;
}
