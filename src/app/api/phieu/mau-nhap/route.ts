import { NextResponse } from "next/server";
import { buildImportTemplate } from "@/lib/excel/request-import";
import { vi } from "@/lib/i18n/vi";
import { loadMaterials } from "@/lib/material-catalog";

export const runtime = "nodejs";

// Tải file mẫu nhập vật tư, kèm danh mục vật tư hiện tại để chọn tên
export async function GET(req: Request) {
  const type = new URL(req.url).searchParams.get("loai") === "steel" ? "steel" : "other";
  const materials = await loadMaterials();
  if (!materials)
    return NextResponse.json(
      { code: "NOT_ALLOWED", message: vi.errors.NOT_ALLOWED },
      { status: 401 },
    );
  const buf = await buildImportTemplate(type, materials);
  const name = `Mau nhap vat tu ${type === "steel" ? "Thep" : "Khac"}.xlsx`;
  return new NextResponse(new Uint8Array(buf), {
    headers: {
      "Content-Type": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
      "Content-Disposition": `attachment; filename="${name}"; filename*=UTF-8''${encodeURIComponent(name)}`,
      "Cache-Control": "no-store",
    },
  });
}
