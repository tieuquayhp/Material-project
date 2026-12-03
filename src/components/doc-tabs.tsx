import { SubTabs } from "@/components/nav-links";

export function DocTabs() {
  return (
    <SubTabs
      label="Sổ văn bản"
      items={[
        { href: "/van-ban/tong-quan", label: "Tổng quan" },
        { href: "/van-ban/den", label: "Văn bản đến" },
        { href: "/van-ban/di", label: "Văn bản đi" },
      ]}
    />
  );
}
