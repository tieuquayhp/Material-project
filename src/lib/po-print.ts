import "server-only";
import { supabaseServer } from "@/lib/supabase/server";
import type { PrintDefaults } from "@/components/po-actions";

// Giá trị mặc định khi in đơn, theo trang web cũ
export const PRINT_DEFAULTS = {
  dd: "Ấp Thạnh Đức, xã Đại Ngãi, thành phố Cần Thơ",
  nn: "Trương Minh Thưởng",
  sdt: "0859000544",
};
const pad2 = (n: number) => String(n).padStart(2, "0");

/** Thông tin in đơn: lấy từ lần in trước, nếu chưa có thì suy ra (đợt theo thứ tự đơn của NCC, HĐNT của đơn trước) */
export async function printDefaults(o: {
  id: string;
  supplier_id: string;
  order_date: string;
  print_info: Record<string, string>;
}): Promise<PrintDefaults> {
  const sb = await supabaseServer();
  const { data: sup } = await sb
    .from("suppliers")
    .select("contract_no")
    .eq("id", o.supplier_id)
    .maybeSingle();
  const { data: same } = await sb
    .from("purchase_orders")
    .select("id, order_date, po_no, print_info")
    .eq("supplier_id", o.supplier_id)
    .neq("status", "cancelled")
    .order("order_date")
    .order("po_no");
  const list = same ?? [];
  const idx = list.findIndex((x) => x.id === o.id);
  // số HĐNT: lấy của đơn in trước cùng NCC, chưa có thì lấy trong danh mục NCC
  const hdPrev =
    [...list].reverse().find((x) => (x.print_info as Record<string, string>)?.hd)?.print_info?.hd ||
    sup?.contract_no ||
    "";
  const [y, m, d] = o.order_date.split("-").map(Number);
  const next = new Date(Date.UTC(y, m - 1, d + 1));
  const pi = o.print_info ?? {};
  return {
    dot: pi.dot ?? pad2(idx + 1 || list.length + 1),
    hd: pi.hd ?? hdPrev,
    loai: pi.loai ?? "",
    tg:
      pi.tg ??
      `Từ ngày ${pad2(next.getUTCDate())}/${pad2(next.getUTCMonth() + 1)}/${next.getUTCFullYear()}`,
    dd: pi.dd ?? PRINT_DEFAULTS.dd,
    nn: pi.nn ?? PRINT_DEFAULTS.nn,
    sdt: pi.sdt ?? PRINT_DEFAULTS.sdt,
  };
}
