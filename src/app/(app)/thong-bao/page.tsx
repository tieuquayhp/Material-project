import Link from "next/link";
import { supabaseServer } from "@/lib/supabase/server";
import { can, getMe } from "@/lib/data";
import {
  kindLabel,
  loadNotifications,
  NOTIFICATION_KINDS,
  safeLink,
  timeAgo,
} from "@/lib/notifications";
import { MarkAllRead, NotificationSettings } from "@/components/notification-settings";
import {
  Card,
  EmptyState,
  PageHeader,
  RowList,
  SectionTitle,
  cx,
  rowLinkCls,
} from "@/components/ui";

export const metadata = { title: "Thông báo" };

/** Danh sách đầy đủ thông báo của mình + cài đặt bật/tắt từng loại */
export default async function NotificationsPage() {
  const me = await getMe();
  const sb = await supabaseServer();
  const [rows, { data: prefs }] = await Promise.all([
    loadNotifications(sb),
    sb.from("notification_prefs").select("kind, enabled"),
  ]);
  const off = new Set((prefs ?? []).filter((p) => !p.enabled).map((p) => p.kind as string));
  const kinds = NOTIFICATION_KINDS.filter((k) => can(me, k.perm)).map((k) => ({
    kind: k.kind,
    label: k.label,
    hint: k.hint,
    enabled: !off.has(k.kind),
  }));
  const unread = rows.filter((r) => !r.read_at).length;

  return (
    <section className="flex flex-col gap-4">
      <PageHeader title="Thông báo">
        {unread > 0 && <span className="num text-sm text-[var(--muted)]">{unread} chưa đọc</span>}
        <MarkAllRead disabled={unread === 0} />
      </PageHeader>

      {rows.length === 0 ? (
        <EmptyState>Chưa có thông báo nào.</EmptyState>
      ) : (
        <RowList>
          {rows.map((n) => (
            <li key={n.id}>
              <Link
                href={safeLink(n.link)}
                className={cx(rowLinkCls, !n.read_at && "bg-[var(--accent-soft)]/40")}
              >
                <span className="flex min-w-0 gap-3">
                  <span
                    className={cx(
                      "mt-1.5 size-2 shrink-0 rounded-full",
                      n.read_at ? "bg-transparent" : "bg-[var(--accent)]",
                    )}
                    aria-hidden="true"
                  />
                  <span className="min-w-0">
                    <span className="block font-semibold">{n.title || kindLabel(n.kind)}</span>
                    {n.body && <span className="block text-sm text-[var(--muted)]">{n.body}</span>}
                    <span className="mt-0.5 block text-xs text-[var(--muted)]">
                      {kindLabel(n.kind)} · {timeAgo(n.created_at)}
                      {!n.read_at && <span className="sr-only"> · chưa đọc</span>}
                    </span>
                  </span>
                </span>
              </Link>
            </li>
          ))}
        </RowList>
      )}

      {kinds.length > 0 && (
        <Card>
          <SectionTitle aside="Chỉ áp dụng cho tài khoản của bạn">Nhận thông báo</SectionTitle>
          <NotificationSettings kinds={kinds} />
        </Card>
      )}
    </section>
  );
}
