import { NextResponse } from "next/server";
import { supabaseServer } from "@/lib/supabase/server";
import { loadGatePass } from "@/lib/gate-pass-data";
import { GATE_DOCS, buildGateDoc, craneDrivers, type GateDocKey } from "@/lib/word/gate-pass-docs";
import { vi } from "@/lib/i18n/vi";

export const runtime = "nodejs";

const err = (status: number, code: keyof typeof vi.errors, message?: string) =>
  NextResponse.json({ code, message: message ?? vi.errors[code] }, { status });

/** Tải file Word: /api/giay-vao-cong/{id}/giay-phep | visitor-request | safety-induction */
export async function GET(_req: Request, { params }: { params: Promise<{ id: string; doc: string }> }) {
  const { id, doc } = await params;
  if (!(doc in GATE_DOCS)) return err(404, "NOT_ALLOWED");
  const key = doc as GateDocKey;
  const { data: auth } = await (await supabaseServer()).auth.getUser();
  if (!auth.user) return err(401, "NOT_ALLOWED");
  const g = await loadGatePass(id);
  if (!g) return err(404, "NOT_ALLOWED");
  if (key !== "giay-phep" && craneDrivers(g).length === 0)
    return err(400, "VALIDATION", "Giấy này không có xe cẩu nên không cần Visitor request / Safety induction");
  try {
    const buf = await buildGateDoc(key, g);
    const name = `${GATE_DOCS[key].label} ${g.pass_no}.docx`.replace(/[\\/:*?"<>|]+/g, "-");
    return new NextResponse(new Uint8Array(buf), {
      headers: {
        "Content-Type": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "Content-Disposition": `attachment; filename="${name.replace(/[^\x20-\x7e]/g, "_")}"; filename*=UTF-8''${encodeURIComponent(name)}`,
        "Cache-Control": "no-store",
      },
    });
  } catch (e) {
    console.error("gate pass docx failed", e);
    return err(500, "TEMPLATE_INVALID");
  }
}
