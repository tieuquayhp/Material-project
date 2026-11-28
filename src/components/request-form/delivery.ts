import type { Catalog } from "@/lib/data";

/** Danh sách cấu hình cho công ty: mục riêng của công ty xếp trước mục dùng chung */
export function optionsFor(catalog: Catalog, kind: "receiver" | "place", companyId: string) {
  return catalog.deliveryOptions
    .filter((o) => o.kind === kind && (!o.company_id || o.company_id === companyId))
    .sort((a, b) => Number(!!b.company_id) - Number(!!a.company_id));
}
export function defaultOption(catalog: Catalog, kind: "receiver" | "place", companyId: string) {
  const list = optionsFor(catalog, kind, companyId);
  return (list.find((o) => o.is_default) ?? (list.length === 1 ? list[0] : undefined))?.value ?? "";
}
