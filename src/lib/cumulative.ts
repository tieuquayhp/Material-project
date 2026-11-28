// Lũy kế kỳ trước của dòng phiếu: phiếu đã gửi duyệt dùng số đã chụp; phiếu nháp tính tạm từ lũy kế đầu kỳ + phiếu đã duyệt.
import "server-only";
import { formatNumber } from "@/lib/format";

type Sb = { rpc: (fn: string, args: Record<string, unknown>) => PromiseLike<{ data: unknown }> };
export type CumLine = {
  id: string;
  qty_requested: number | null;
  kg_requested?: number | null;
  prev_qty?: number | null;
  prev_pcs: number | null;
  prev_kg: number | null;
};
type Row = { line_id: string; prev_qty: number; prev_pcs: number; prev_kg: number };

/** Điền prev_* cho phiếu nháp (chưa chụp). Trả lại mảng mới, không đổi mảng gốc. */
export async function withCumulative<L extends CumLine>(
  sb: Sb,
  requestId: string,
  status: string,
  steel: boolean,
  lines: L[],
): Promise<L[]> {
  if (status !== "draft" || !lines.length) return lines;
  const { data } = await sb.rpc("request_cumulative", { p_request: requestId });
  const byId = new Map(((data as Row[] | null) ?? []).map((r) => [r.line_id, r]));
  return lines.map((l) => {
    const c = byId.get(l.id);
    if (!c) return l;
    return {
      ...l,
      prev_qty: c.prev_qty,
      prev_pcs: steel ? c.prev_pcs : l.prev_pcs,
      prev_kg: steel ? c.prev_kg : l.prev_kg,
    };
  });
}

/** Dòng chú thích lũy kế trên trang chi tiết phiếu, rỗng khi chưa có số */
export function cumulativeNote(l: CumLine, steel: boolean, unit: string): string {
  if (steel) {
    if (l.prev_pcs == null && l.prev_kg == null) return "";
    const pcs = (l.prev_pcs ?? 0) + (l.qty_requested ?? 0);
    const kg = (l.prev_kg ?? 0) + (l.kg_requested ?? 0);
    return `Lũy kế kỳ trước: ${formatNumber(l.prev_pcs)} cây / ${formatNumber(l.prev_kg)} kg · Đến hết kỳ này: ${formatNumber(pcs)} cây / ${formatNumber(kg)} kg`;
  }
  if (l.prev_qty == null) return "";
  return `Lũy kế kỳ trước: ${formatNumber(l.prev_qty)} ${unit} · Đến hết kỳ này: ${formatNumber(l.prev_qty + (l.qty_requested ?? 0))} ${unit}`;
}
