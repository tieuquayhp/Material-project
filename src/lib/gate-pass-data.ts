import "server-only";
import { supabaseServer } from "@/lib/supabase/server";
import type { GatePassPurpose, GatePassStatus } from "@/lib/gate-pass-types";

export interface GatePassDetail {
  id: string;
  pass_no: string;
  company_id: string;
  purpose: GatePassPurpose;
  supplier_id: string | null;
  content: string;
  work_area: string;
  gate: string;
  valid_from: string;
  valid_to: string;
  contact_name: string;
  contact_phone: string;
  note: string;
  status: GatePassStatus;
  created_at: string;
  submitted_at: string | null;
  decided_at: string | null;
  decision_note: string;
  companies: { name: string } | null;
  suppliers: { name: string } | null;
  creator: { full_name: string; position: string } | null;
  decider: { full_name: string; position: string } | null;
  gate_pass_people: { line_no: number; full_name: string; id_number: string; birth_year: number | null; phone: string; job: string; note: string }[];
  gate_pass_vehicles: { line_no: number; plate_no: string; vehicle_type: string; driver_name: string; cargo: string; note: string }[];
}

export async function loadGatePass(id: string): Promise<GatePassDetail | null> {
  if (!/^[0-9a-f-]{36}$/i.test(id)) return null;
  const sb = await supabaseServer();
  const { data } = await sb
    .from("gate_passes")
    .select(
      `*, companies(name), suppliers(name),
       creator:profiles!gate_passes_created_by_fkey(full_name, position),
       decider:profiles!gate_passes_decided_by_fkey(full_name, position),
       gate_pass_people(line_no, full_name, id_number, birth_year, phone, job, note),
       gate_pass_vehicles(line_no, plate_no, vehicle_type, driver_name, cargo, note)`,
    )
    .eq("id", id)
    .maybeSingle();
  if (!data) return null;
  const d = data as unknown as GatePassDetail;
  d.gate_pass_people.sort((a, b) => a.line_no - b.line_no);
  d.gate_pass_vehicles.sort((a, b) => a.line_no - b.line_no);
  return d;
}

export async function getSuppliers() {
  const sb = await supabaseServer();
  const { data } = await sb.from("suppliers").select("id, code, name").order("name");
  return (data ?? []) as { id: string; code: string | null; name: string }[];
}
