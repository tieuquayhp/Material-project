const dateFmt = new Intl.DateTimeFormat("vi-VN", { day: "2-digit", month: "2-digit", year: "numeric" });
const numFmt = new Intl.NumberFormat("vi-VN");

/** "2026-10-07" → "07/10/2026" */
export function formatDate(iso: string | null | undefined): string {
  if (!iso) return "";
  const [y, m, d] = iso.slice(0, 10).split("-").map(Number);
  return dateFmt.format(new Date(Date.UTC(y, m - 1, d, 12)));
}

/** 3327 → "3.327" */
export function formatNumber(n: number | null | undefined): string {
  return n == null || Number.isNaN(n) ? "" : numFmt.format(n);
}
