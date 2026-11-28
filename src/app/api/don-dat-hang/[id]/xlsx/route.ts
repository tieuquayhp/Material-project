import { NextResponse } from "next/server";
import { z } from "zod";
import { supabaseServer } from "@/lib/supabase/server";
import { buildPurchaseOrderXlsx, poFileName } from "@/lib/excel/purchase-order";
import { vi } from "@/lib/i18n/vi";

export const runtime = "nodejs";

const printSchema = z.object({
  dot: z.string().max(50).default(""),
  hd: z.string().max(200).default(""),
  loai: z.string().max(300).default(""),
  tg: z.string().max(200).default(""),
  dd: z.string().max(300).default(""),
  nn: z.string().max(100).default(""),
  sdt: z.string().max(50).default(""),
});
const err = (status: number, code: keyof typeof vi.errors) =>
  NextResponse.json({ code, message: vi.errors[code] }, { status });

// Tạo file đơn đặt hàng theo mẫu; thông tin in được lưu lại khi người dùng có quyền sửa đơn
export async function POST(req: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const parsed = printSchema.safeParse(await req.json().catch(() => ({})));
  if (!parsed.success) return err(400, "VALIDATION");
  const ex = Object.fromEntries(
    Object.entries(parsed.data).map(([k, v]) => [k, v.trim()]),
  ) as z.infer<typeof printSchema>;
  const sb = await supabaseServer();
  const { data: auth } = await sb.auth.getUser();
  if (!auth.user) return err(401, "NOT_ALLOWED");
  const { data: o } = await sb
    .from("purchase_orders")
    .select(
      "po_no, order_date, suppliers(name), purchase_order_lines(line_no, name, unit, qty_ordered, note)",
    )
    .eq("id", id)
    .single();
  if (!o) return err(404, "NOT_ALLOWED");
  await sb.rpc("save_po_print_info", { p_id: id, p_info: ex }); // người chỉ xem thì bỏ qua lỗi quyền
  const supplier = (o.suppliers as unknown as { name: string } | null)?.name ?? "";
  type L = { line_no: number; name: string; unit: string; qty_ordered: number; note: string };
  const buf = await buildPurchaseOrderXlsx(
    {
      po_no: o.po_no,
      order_date: o.order_date,
      supplier,
      lines: ((o.purchase_order_lines ?? []) as L[])
        .sort((a, b) => a.line_no - b.line_no)
        .map((l) => ({ name: l.name, unit: l.unit, qty: Number(l.qty_ordered), note: l.note })),
    },
    ex,
  );
  const name = poFileName(o.po_no, supplier);
  return new NextResponse(new Uint8Array(buf), {
    headers: {
      "Content-Type": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
      "Content-Disposition": `attachment; filename="${name.replace(/[^\x20-\x7e]/g, "_")}"; filename*=UTF-8''${encodeURIComponent(name)}`,
      "Cache-Control": "no-store",
    },
  });
}
