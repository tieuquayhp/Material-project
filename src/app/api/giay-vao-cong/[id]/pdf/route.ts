import { NextResponse } from "next/server";
import { supabaseServer } from "@/lib/supabase/server";
import { loadGatePass } from "@/lib/gate-pass-data";
import { renderGatePassPdf } from "@/lib/pdf/gate-pass-pdf";
import { vi } from "@/lib/i18n/vi";

export const runtime = "nodejs";

const err = (status: number, code: keyof typeof vi.errors) =>
  NextResponse.json({ code, message: vi.errors[code] }, { status });

export async function GET(_req: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const { data: auth } = await (await supabaseServer()).auth.getUser();
  if (!auth.user) return err(401, "NOT_ALLOWED");
  const g = await loadGatePass(id);
  if (!g) return err(404, "NOT_ALLOWED");
  try {
    const pdf = await renderGatePassPdf({
      passNo: g.pass_no,
      companyName: g.companies?.name ?? "",
      projectName: vi.app.project.replace(/^Dự án\s+/, ""),
      purpose: vi.gatePassPurpose[g.purpose],
      supplierName: g.suppliers?.name ?? "",
      content: g.content,
      workArea: g.work_area,
      gate: g.gate,
      validFrom: g.valid_from,
      validTo: g.valid_to,
      contactName: g.contact_name,
      contactPhone: g.contact_phone,
      note: g.note,
      createdAt: new Date(Date.parse(g.created_at) + 7 * 3600e3).toISOString(),
      creator: { name: g.creator?.full_name ?? "", position: g.creator?.position ?? "" },
      approved:
        g.status === "approved" && g.decided_at
          ? {
              name: g.decider?.full_name ?? "",
              at: new Date(g.decided_at).toLocaleString("vi-VN", { timeZone: "Asia/Ho_Chi_Minh", dateStyle: "short", timeStyle: "short" }),
            }
          : null,
      people: g.gate_pass_people.map((x) => ({ fullName: x.full_name, idNumber: x.id_number, birthYear: x.birth_year, phone: x.phone, job: x.job })),
      vehicles: g.gate_pass_vehicles.map((x) => ({ plateNo: x.plate_no, vehicleType: x.vehicle_type, driverName: x.driver_name, cargo: x.cargo })),
    });
    const name = `GVC_${g.pass_no.replace(/[\\/:*?"<>|\s]+/g, "-")}.pdf`;
    return new NextResponse(new Uint8Array(pdf), {
      headers: {
        "Content-Type": "application/pdf",
        "Content-Disposition": `inline; filename="${name.replace(/[^\x20-\x7e]/g, "_")}"; filename*=UTF-8''${encodeURIComponent(name)}`,
        "Cache-Control": "no-store",
      },
    });
  } catch (e) {
    console.error("gate pass pdf failed", e);
    return err(500, "UNKNOWN");
  }
}
