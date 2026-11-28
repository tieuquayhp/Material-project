import { NextResponse } from "next/server";
import { parseImportFile } from "@/lib/excel/request-import";
import { vi } from "@/lib/i18n/vi";
import { loadMaterials } from "@/lib/material-catalog";

export const runtime = "nodejs";
const MAX = 5 * 1024 * 1024;

// Đọc file vật tư người dùng điền, đối chiếu với danh mục và trả về để xem lại trước khi thêm vào phiếu
export async function POST(req: Request) {
  const type = new URL(req.url).searchParams.get("loai") === "steel" ? "steel" : "other";
  const materials = await loadMaterials();
  if (!materials) return NextResponse.json({ message: vi.errors.NOT_ALLOWED }, { status: 401 });
  const fd = await req.formData().catch(() => null);
  const file = fd?.get("file");
  if (!(file instanceof File))
    return NextResponse.json({ message: "Chưa chọn file" }, { status: 400 });
  if (file.size > MAX) return NextResponse.json({ message: "File lớn hơn 5 MB" }, { status: 400 });
  try {
    return NextResponse.json(await parseImportFile(await file.arrayBuffer(), type, materials));
  } catch (e) {
    return NextResponse.json({ message: (e as Error).message }, { status: 400 });
  }
}
