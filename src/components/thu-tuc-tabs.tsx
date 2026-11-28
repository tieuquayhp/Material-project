import { SubTabs } from "@/components/nav-links";

/** Tab phụ trong mục Thủ tục. Thêm thủ tục mới vào danh sách này. */
export function ThuTucTabs() {
  return <SubTabs label="Mục thủ tục" items={[{ href: "/thu-tuc/giay-vao-cong", label: "Giấy vào cổng" }]} />;
}
