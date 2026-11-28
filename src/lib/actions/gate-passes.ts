"use server";
import { revalidatePath } from "next/cache";
import { z } from "zod";
import { supabaseServer } from "@/lib/supabase/server";
import { fail, ok, type ActionResult } from "./result";
import { fromDbError } from "./db-error";

const s = z.string().trim().default("");
const itemSchema = z.object({
  name: z.string().trim().min(1, "Mỗi dòng vật tư cần có tên"),
  registerNo: s,
  itemType: s,
  unit: s,
  qty: s.refine((v) => v === "" || Number(v.replace(",", ".")) >= 0, "Số lượng không hợp lệ"),
  receiverId: s,
  plateNo: s,
  remark: s,
});
const vehicleSchema = z.object({
  plateNo: z.string().trim().min(1, "Mỗi xe cần có biển số"),
  vehicleType: s,
  isCrane: z.boolean().default(false),
  driverName: s,
  driverIdNumber: s,
  driverAddress: s,
  driverPhone: s,
  driverCompany: s,
});
const schema = z
  .object({
    passNo: s,
    ctrCode: s,
    companyId: z.string().uuid("Chọn công ty"),
    supplierId: s,
    requestDate: z.string().min(1, "Cần ngày yêu cầu"),
    contractorName: s,
    packageName: s,
    requesterName: s,
    requesterPosition: s,
    requesterPhone: s,
    transportMeans: s,
    bringInFrom: z.string().min(1, "Cần ngày mang vào"),
    bringInTo: z.string().min(1, "Cần ngày kết thúc"),
    bringInTime: s,
    gate: s,
    visitPurpose: s,
    visitorRequesterName: s,
    visitorRequesterPosition: s,
    visitorRequesterCompany: s,
    visitorRequesterPhone: s,
    note: s,
    items: z.array(itemSchema).min(1, "Cần ít nhất một dòng vật tư thiết bị"),
    vehicles: z.array(vehicleSchema),
  })
  .refine((v) => v.bringInTo >= v.bringInFrom, "Ngày kết thúc phải từ ngày bắt đầu trở đi")
  .refine(
    (v) => v.vehicles.filter((x) => x.isCrane).every((x) => x.driverName && x.driverIdNumber),
    "Xe cẩu cần có tên và CCCD lái xe (để lập Visitor request)",
  );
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
  // lưu đầu giấy + vật tư + xe trong một transaction (RPC save_gate_pass)
  const { data, error } = await sb.rpc("save_gate_pass", {
    p: {
      id: id ?? "",
      pass_no: v.passNo,
      ctr_code: v.ctrCode,
      company_id: v.companyId,
      supplier_id: v.supplierId,
      request_date: v.requestDate,
      contractor_name: v.contractorName,
      package_name: v.packageName,
      requester_name: v.requesterName,
      requester_position: v.requesterPosition,
      requester_phone: v.requesterPhone,
      transport_means: v.transportMeans,
      bring_in_from: v.bringInFrom,
      bring_in_to: v.bringInTo,
      bring_in_time: v.bringInTime,
      gate: v.gate,
      visit_purpose: v.visitPurpose,
      visitor_requester_name: v.visitorRequesterName,
      visitor_requester_position: v.visitorRequesterPosition,
      visitor_requester_company: v.visitorRequesterCompany,
      visitor_requester_phone: v.visitorRequesterPhone,
      note: v.note,
      items: v.items.map((x) => ({
        name: x.name, register_no: x.registerNo, item_type: x.itemType, unit: x.unit,
        qty: x.qty.replace(",", "."), remark: x.remark,
        receiver_company_id: x.receiverId, plate_no: x.plateNo,
      })),
      vehicles: v.vehicles.map((x) => ({
        plate_no: x.plateNo, vehicle_type: x.vehicleType, is_crane: x.isCrane, driver_name: x.driverName,
        driver_id_number: x.driverIdNumber, driver_address: x.driverAddress, driver_phone: x.driverPhone,
        driver_company: x.driverCompany,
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
export async function recordGatePassResult(id: string, approved: boolean, note: string) {
  if (!approved && !note.trim()) return fail("VALIDATION", "Cần ghi lý do CĐT không đồng ý");
  return call("record_gate_pass_result", { p_id: id, p_approved: approved, p_note: note }, id);
}
export async function cancelGatePass(id: string) {
  return call("cancel_gate_pass", { p_id: id }, id);
}
