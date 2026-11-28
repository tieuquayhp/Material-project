"use server";
import { revalidatePath } from "next/cache";
import { z } from "zod";
import { supabaseServer } from "@/lib/supabase/server";
import { fail, ok, type ActionResult } from "./result";
import { fromDbError } from "./db-error";

const personSchema = z.object({
  fullName: z.string().trim().min(1, "Mỗi người cần có họ tên"),
  idNumber: z.string().trim().default(""),
  birthYear: z
    .string()
    .trim()
    .default("")
    .refine((v) => v === "" || /^(19|20)\d{2}$/.test(v), "Năm sinh phải là 4 chữ số"),
  phone: z.string().trim().default(""),
  job: z.string().trim().default(""),
  note: z.string().trim().default(""),
});
const vehicleSchema = z.object({
  plateNo: z.string().trim().min(1, "Mỗi xe cần có biển số"),
  vehicleType: z.string().trim().default(""),
  driverName: z.string().trim().default(""),
  cargo: z.string().trim().default(""),
  note: z.string().trim().default(""),
});
const schema = z
  .object({
    passNo: z.string().trim().default(""),
    companyId: z.string().uuid("Chọn công ty"),
    purpose: z.enum(["delivery", "work", "equipment", "visit"]),
    supplierId: z.string().default(""),
    content: z.string().trim().default(""),
    workArea: z.string().trim().default(""),
    gate: z.string().trim().default(""),
    validFrom: z.string().min(1, "Cần ngày bắt đầu"),
    validTo: z.string().min(1, "Cần ngày hết hạn"),
    contactName: z.string().trim().default(""),
    contactPhone: z.string().trim().default(""),
    note: z.string().trim().default(""),
    people: z.array(personSchema),
    vehicles: z.array(vehicleSchema),
  })
  .refine((v) => v.people.length + v.vehicles.length > 0, "Cần ít nhất một người hoặc một xe")
  .refine((v) => v.validTo >= v.validFrom, "Ngày hết hạn phải từ ngày bắt đầu trở đi");
export type GatePassInput = z.input<typeof schema>;

function refresh(id?: string) {
  revalidatePath("/thu-tuc/giay-vao-cong");
  if (id) revalidatePath(`/thu-tuc/giay-vao-cong/${id}`);
}

export async function saveGatePass(id: string | null, input: GatePassInput): Promise<ActionResult<{ id: string }>> {
  const parsed = schema.safeParse(input);
  if (!parsed.success) return fail("VALIDATION", parsed.error.issues[0]?.message);
  const v = parsed.data;
  const sb = await supabaseServer();
  // lưu đầu giấy + danh sách người/xe trong một transaction (RPC save_gate_pass)
  const { data, error } = await sb.rpc("save_gate_pass", {
    p: {
      id: id ?? "",
      pass_no: v.passNo,
      company_id: v.companyId,
      purpose: v.purpose,
      supplier_id: v.supplierId,
      content: v.content,
      work_area: v.workArea,
      gate: v.gate,
      valid_from: v.validFrom,
      valid_to: v.validTo,
      contact_name: v.contactName,
      contact_phone: v.contactPhone,
      note: v.note,
      people: v.people.map((x) => ({
        full_name: x.fullName, id_number: x.idNumber, birth_year: x.birthYear, phone: x.phone, job: x.job, note: x.note,
      })),
      vehicles: v.vehicles.map((x) => ({
        plate_no: x.plateNo, vehicle_type: x.vehicleType, driver_name: x.driverName, cargo: x.cargo, note: x.note,
      })),
    },
  });
  if (error) return fromDbError(error);
  refresh(data as string);
  return ok({ id: data as string });
}

async function call(fn: string, args: Record<string, unknown>, id: string): Promise<ActionResult<null>> {
  const sb = await supabaseServer();
  const { error } = await sb.rpc(fn, args);
  if (error) return fromDbError(error);
  refresh(id);
  return ok(null);
}

export async function submitGatePass(id: string) {
  return call("submit_gate_pass", { p_id: id }, id);
}
export async function decideGatePass(id: string, approve: boolean, note: string) {
  if (!approve && !note.trim()) return fail("VALIDATION", "Cần ghi lý do trả lại");
  return call("decide_gate_pass", { p_id: id, p_approve: approve, p_note: note }, id);
}
export async function cancelGatePass(id: string) {
  return call("cancel_gate_pass", { p_id: id }, id);
}
