import "server-only";
import { supabaseServer } from "@/lib/supabase/server";
import type { GatePassStatus } from "@/lib/gate-pass-types";

export interface GatePassDetail {
  id: string;
  pass_no: string;
  pass_seq: number | null;
  ctr_code: string;
  company_id: string;
  supplier_id: string | null;
  request_date: string;
  contractor_name: string;
  package_name: string;
  requester_name: string;
  requester_position: string;
  requester_phone: string;
  transport_means: string;
  bring_in_from: string;
  bring_in_to: string;
  bring_in_time: string;
  gate: string;
  visit_purpose: string;
  visitor_requester_name: string;
  visitor_requester_position: string;
  visitor_requester_company: string;
  visitor_requester_phone: string;
  note: string;
  status: GatePassStatus;
  created_at: string;
  created_by: string | null;
  decided_at: string | null;
  decision_note: string;
  companies: { name: string; number_suffix: string; number_aliases: string[] } | null;
  suppliers: { name: string } | null;
  creator: { full_name: string } | null;
  gate_pass_items: { line_no: number; name: string; register_no: string; item_type: string; unit: string; qty: number | null; remark: string; receiver_company_id: string | null; plate_no: string; receiver: { name: string } | null }[];
  gate_pass_vehicles: {
    line_no: number;
    plate_no: string;
    vehicle_type: string;
    is_crane: boolean;
    driver_name: string;
    driver_id_number: string;
    driver_address: string;
    driver_phone: string;
    driver_company: string;
  }[];
}

export async function loadGatePass(id: string): Promise<GatePassDetail | null> {
  if (!/^[0-9a-f-]{36}$/i.test(id)) return null;
  const sb = await supabaseServer();
  const { data } = await sb
    .from("gate_passes")
    .select(
      `*, companies(name, number_suffix, number_aliases), suppliers(name),
       creator:profiles!gate_passes_created_by_fkey(full_name),
       gate_pass_items(line_no, name, register_no, item_type, unit, qty, remark, receiver_company_id, plate_no, receiver:companies(name)),
       gate_pass_vehicles(line_no, plate_no, vehicle_type, is_crane, driver_name, driver_id_number, driver_address, driver_phone, driver_company)`,
    )
    .eq("id", id)
    .maybeSingle();
  if (!data) return null;
  const d = data as unknown as GatePassDetail;
  d.gate_pass_items.sort((a, b) => a.line_no - b.line_no);
  d.gate_pass_vehicles.sort((a, b) => a.line_no - b.line_no);
  return d;
}

/** Giấy gần nhất của công ty: lấy lại người yêu cầu, người HSE, gói thầu… để điền sẵn giấy mới */
export async function lastGatePass(companyId: string | null) {
  const sb = await supabaseServer();
  let q = sb.from("gate_passes").select("id").order("created_at", { ascending: false }).limit(1);
  if (companyId) q = q.eq("company_id", companyId);
  const { data } = await q.maybeSingle();
  return data ? loadGatePass(data.id as string) : null;
}

export async function getSuppliers() {
  const sb = await supabaseServer();
  const { data } = await sb.from("suppliers").select("id, name").eq("is_active", true).order("name");
  return (data ?? []) as { id: string; name: string }[];
}

/** Tên viết tắt công ty dùng trong ghi chú "Cấp BĐVĐ xe …": ưu tiên dạng BĐxx */
export function companyShort(c: { number_suffix: string; number_aliases: string[] } | null | undefined): string {
  if (!c) return "";
  return [c.number_suffix, ...(c.number_aliases ?? [])].find((x) => x.startsWith("BĐ")) ?? c.number_suffix;
}

export async function companyOptions() {
  const sb = await supabaseServer();
  const { data } = await sb.from("companies").select("id, name, number_suffix, number_aliases").eq("is_active", true).order("code");
  return (data ?? []).map((c) => ({ id: c.id as string, name: c.name as string, short: companyShort(c) }));
}
