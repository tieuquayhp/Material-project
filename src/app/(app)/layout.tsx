import Link from "next/link";
import { vi } from "@/lib/i18n/vi";
import { can, canAdmin, getMe, getPendingCount } from "@/lib/data";
import { signOut } from "@/lib/actions/requests";
import { supabaseServer } from "@/lib/supabase/server";
import { Icon } from "@/components/icons";
import { MainNav, type NavItem } from "@/components/nav-links";
import { NotificationBell } from "@/components/notification-bell";
import { loadBell } from "@/lib/notifications";

export default async function AppLayout({ children }: { children: React.ReactNode }) {
  const me = await getMe();
  // chấm đỏ số phiếu chờ duyệt và chuông thông báo — chạy song song cho nhanh
  const sb = await supabaseServer();
  const [pending, bell] = await Promise.all([
    can(me, "requests.approve") ? getPendingCount() : Promise.resolve(0),
    me
      ? // tạo thông báo hợp đồng sắp hết hạn (tối đa 1 lần/giờ/người) rồi lấy số chưa đọc
        sb.rpc("ensure_expiry_notifications").then(() => loadBell(sb))
      : Promise.resolve({ unread: 0, items: [] as Awaited<ReturnType<typeof loadBell>>["items"] }),
  ]);
  // mục chính; Tổng quan là trang mở đầu, vào bằng logo
  // mục Quản lý vật tư mở tab đầu tiên người dùng được xem
  const vtHome = can(me, "requests.view")
    ? "/phieu"
    : can(me, "requests.approve")
      ? "/cho-duyet"
      : can(me, "po.view")
        ? "/don-dat-hang"
        : can(me, "materials.view")
          ? "/vat-tu"
          : null;
  const nav: NavItem[] = [
    ...(vtHome
      ? [
          {
            href: vtHome,
            label: "Quản lý vật tư",
            short: "Vật tư",
            icon: "box",
            badge: pending,
            match: [
              "/phieu",
              "/cho-duyet",
              "/don-dat-hang",
              "/hop-dong",
              "/vat-tu",
              "/nha-cung-cap",
            ],
          } as NavItem,
        ]
      : []),
    ...(can(me, "volume.view")
      ? [
          {
            href: "/khoi-luong",
            label: "Khối lượng",
            short: "Khối lượng",
            icon: "chart",
          } as NavItem,
        ]
      : []),
    ...(can(me, "payments.view") || can(me, "payments.write")
      ? [
          {
            href: "/ho-so-thanh-toan",
            label: "Hồ sơ thanh toán",
            short: "Hồ sơ TT",
            icon: "clipboard",
          } as NavItem,
        ]
      : []),
    ...(can(me, "docs.view") || can(me, "docs.write")
      ? [
          {
            href: "/van-ban/tong-quan",
            label: "Văn bản",
            short: "Văn bản",
            icon: "file",
            match: ["/van-ban"],
          } as NavItem,
        ]
      : []),
    ...(canAdmin(me)
      ? [{ href: "/quan-tri", label: "Quản trị", icon: "settings" } as NavItem]
      : []),
  ];
  const initials =
    (me?.fullName || me?.email || "?").trim().split(/\s+/).at(-1)?.[0]?.toUpperCase() ?? "?";

  return (
    <>
      <header className="sticky top-0 z-20 bg-[var(--top)] text-white">
        <div className="mx-auto max-w-6xl px-4">
          <div className="flex h-14 items-center gap-4">
            <Link href="/tong-quan" className="flex min-w-0 items-center gap-2.5" title="Tổng quan">
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img
                src="/logo-bdcc.png"
                alt="BDCC"
                width={56}
                height={28}
                className="h-7 w-14 shrink-0 rounded-md bg-white object-contain p-0.5"
              />
              <span className="min-w-0 leading-tight">
                <span className="block truncate text-sm font-bold">{vi.app.name}</span>
                <span className="hidden truncate text-xs text-[var(--top-ink)] lg:block">
                  {vi.app.project}
                </span>
              </span>
            </Link>
            {me && (
              <div className="ml-auto flex min-w-0 items-center gap-1 sm:gap-2">
                <NotificationBell unread={bell.unread} items={bell.items} />
                <form action={signOut} className="flex min-w-0 items-center gap-2">
                  <span className="hidden min-w-0 text-right leading-tight md:block">
                    <span className="block truncate text-sm font-semibold">
                      {me.fullName || me.email}
                    </span>
                    {me.unitName && (
                      <span className="block truncate text-xs text-[var(--top-ink)]">
                        {me.unitName}
                      </span>
                    )}
                  </span>
                  <span
                    className="grid size-8 shrink-0 place-items-center rounded-full bg-white/15 text-sm font-bold text-white"
                    aria-hidden="true"
                  >
                    {initials}
                  </span>
                  <button
                    title="Đăng xuất"
                    className="inline-flex size-10 shrink-0 items-center justify-center rounded-lg text-[var(--top-ink)] transition-colors hover:bg-white/10 hover:text-white"
                  >
                    <Icon name="logout" />
                    <span className="sr-only">Đăng xuất</span>
                  </button>
                </form>
              </div>
            )}
          </div>
          <MainNav items={nav} variant="top" />
        </div>
      </header>
      <MainNav items={nav} variant="bottom" />
      <main className="mx-auto flex max-w-6xl flex-col gap-4 px-4 py-5 sm:py-6">{children}</main>
    </>
  );
}
