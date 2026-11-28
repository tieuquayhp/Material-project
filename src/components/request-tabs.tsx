import { can, getMe } from "@/lib/data";
import { supabaseServer } from "@/lib/supabase/server";
import { SubTabs } from "@/components/nav-links";

/** Tab phụ trong mục Phiếu đề nghị: danh sách và hàng chờ duyệt (chỉ hiện với người duyệt) */
export async function RequestTabs() {
  const me = await getMe();
  if (!can(me, "approver")) return null;
  const { data } = await (await supabaseServer()).rpc("my_pending_requests");
  const pending = Array.isArray(data) ? data.length : 0;
  return (
    <SubTabs
      label="Mục phiếu đề nghị"
      items={[
        { href: "/phieu", label: "Danh sách phiếu" },
        { href: "/cho-duyet", label: "Chờ tôi duyệt", badge: pending },
      ]}
    />
  );
}
