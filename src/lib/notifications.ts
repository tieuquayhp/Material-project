import type { SupabaseClient } from "@supabase/supabase-js";
import type { Perm } from "@/lib/data";

export type NotificationKind =
  | "pending_approval"
  | "returned"
  | "over_contract"
  | "outside_contract"
  | "contract_expiring"
  | "tracking_import";

export type NotificationRow = {
  id: number;
  kind: string;
  title: string;
  body: string;
  link: string | null;
  read_at: string | null;
  created_at: string;
};

/** Tên các loại thông báo và quyền cần có để nhận loại đó (người không có quyền không thấy dòng cài đặt) */
export const NOTIFICATION_KINDS: {
  kind: NotificationKind;
  label: string;
  hint: string;
  perm: Perm;
}[] = [
  {
    kind: "pending_approval",
    label: "Phiếu chờ duyệt",
    hint: "Có phiếu đề nghị tới bước bạn duyệt",
    perm: "requests.approve",
  },
  {
    kind: "returned",
    label: "Phiếu bị trả lại",
    hint: "Phiếu bạn lập bị trả về Nháp",
    perm: "requests.write",
  },
  {
    kind: "over_contract",
    label: "Vượt khối lượng hợp đồng",
    hint: "Sau khi nạp tracking, lũy kế vượt hợp đồng",
    perm: "volume.view",
  },
  {
    kind: "outside_contract",
    label: "Ngoài hợp đồng",
    hint: "Vật tư đã cấp chưa có trong hợp đồng",
    perm: "volume.view",
  },
  {
    kind: "contract_expiring",
    label: "Hợp đồng sắp hết hạn",
    hint: "Hợp đồng còn ít ngày hiệu lực",
    perm: "contracts.view",
  },
  {
    kind: "tracking_import",
    label: "Đã nạp tracking",
    hint: "Có lần nạp dữ liệu tracking mới",
    perm: "tracking.import",
  },
];

export const kindLabel = (k: string) =>
  NOTIFICATION_KINDS.find((x) => x.kind === k)?.label ?? "Thông báo";

/** Đường dẫn trong app; bỏ qua giá trị lạ để không mở trang ngoài */
export const safeLink = (l: string | null) =>
  l && l.startsWith("/") && !l.startsWith("//") ? l : "/thong-bao";

/** "5 phút trước", "2 ngày trước"… */
export function timeAgo(iso: string) {
  const s = Math.max(0, (Date.now() - new Date(iso).getTime()) / 1000);
  if (s < 60) return "vừa xong";
  if (s < 3600) return `${Math.floor(s / 60)} phút trước`;
  if (s < 86400) return `${Math.floor(s / 3600)} giờ trước`;
  if (s < 7 * 86400) return `${Math.floor(s / 86400)} ngày trước`;
  return new Date(iso).toLocaleDateString("vi-VN");
}

const COLS = "id, kind, title, body, link, read_at, created_at";

/** Số chưa đọc + vài thông báo mới nhất cho chuông trên thanh trên cùng */
export async function loadBell(sb: SupabaseClient, limit = 8) {
  const [{ count }, { data }] = await Promise.all([
    sb.from("notifications").select("id", { count: "exact", head: true }).is("read_at", null),
    sb.from("notifications").select(COLS).order("created_at", { ascending: false }).limit(limit),
  ]);
  return { unread: count ?? 0, items: (data ?? []) as NotificationRow[] };
}

export async function loadNotifications(sb: SupabaseClient, limit = 200) {
  const { data } = await sb
    .from("notifications")
    .select(COLS)
    .order("created_at", { ascending: false })
    .limit(limit);
  return (data ?? []) as NotificationRow[];
}
