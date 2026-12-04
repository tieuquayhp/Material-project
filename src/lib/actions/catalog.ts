"use server";
import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { supabaseServer } from "@/lib/supabase/server";
import { fail, ok, type ActionResult } from "./result";
import { fromDbError } from "./db-error";
import type { FormState } from "./admin";

// Danh mục vật tư, nhà cung cấp và bảng giá NCC. RLS chỉ cho quản trị ghi.
const str = (fd: FormData, k: string) => String(fd.get(k) ?? "").trim();
const bool = (fd: FormData, k: string) => fd.get(k) === "on";
const num = (fd: FormData, k: string) =>
  str(fd, k) === "" ? null : Number(str(fd, k).replace(/\s/g, "").replace(",", "."));

function dbFail(error: { code?: string; message?: string }) {
  if (error.code === "23505") return fail("DUPLICATE_NAME");
  if (error.code === "23503") return fail("IN_USE");
  return fromDbError(error);
}
function refresh(...paths: string[]) {
  ["/vat-tu", "/nha-cung-cap", ...paths].forEach((p) => revalidatePath(p));
}

// ---- vật tư ----
export async function saveMaterial(_: FormState, fd: FormData): Promise<FormState> {
  const row = {
    code: str(fd, "code") || null,
    name: str(fd, "name").replace(/\s+/g, " "),
    unit: str(fd, "unit"),
    group: str(fd, "group") || null,
    is_steel: bool(fd, "is_steel"),
    steel_length_m: num(fd, "steel_length_m"),
    steel_unit_weight: num(fd, "steel_unit_weight"),
    qty_owner_contract: num(fd, "qty_owner_contract"),
    is_active: bool(fd, "is_active"),
    note: str(fd, "note") || null,
    // tên vật tư hay có dấu phẩy (vd "khổ 1,2m") nên chỉ tách theo chấm phẩy hoặc xuống dòng
    aliases: str(fd, "aliases")
      .split(/[;\n]/)
      .map((s) => s.trim())
      .filter(Boolean),
  };
  if (!row.name || !row.unit) return fail("VALIDATION", "Cần nhập tên và đơn vị tính");
  if ([row.steel_length_m, row.steel_unit_weight].some((v) => v != null && !(v > 0)))
    return fail("VALIDATION", "Chiều dài và đơn trọng phải là số dương");
  if (row.qty_owner_contract != null && !(row.qty_owner_contract >= 0)) return fail("VALIDATION", "Khối lượng hợp đồng với CĐT phải là số không âm");
  const sb = await supabaseServer();
  const id = str(fd, "id");
  if (id) {
    const { error } = await sb.from("materials").update(row).eq("id", id);
    if (error) return dbFail(error);
    refresh(`/vat-tu/${id}`);
    return ok(null);
  }
  const { data, error } = await sb.from("materials").insert(row).select("id").single();
  if (error) return dbFail(error);
  refresh();
  redirect(`/vat-tu/${data.id}`);
}

export async function deleteMaterial(id: string): Promise<ActionResult<null>> {
  const sb = await supabaseServer();
  const { error } = await sb.from("materials").delete().eq("id", id);
  if (error) return dbFail(error);
  refresh();
  return ok(null);
}

// ---- nhà cung cấp ----
const SUP_TEXT = [
  "tax_code",
  "contract_no",
  "contact_name",
  "phone",
  "email",
  "address",
  "bank_account",
  "note",
] as const;

export async function saveSupplier(_: FormState, fd: FormData): Promise<FormState> {
  const row = {
    code: str(fd, "code").toUpperCase() || null,
    name: str(fd, "name").replace(/\s+/g, " "),
    is_active: bool(fd, "is_active"),
    ...(Object.fromEntries(SUP_TEXT.map((k) => [k, str(fd, k)])) as Record<
      (typeof SUP_TEXT)[number],
      string
    >),
  };
  if (!row.name) return fail("VALIDATION", "Cần nhập tên nhà cung cấp");
  if (row.email && !/^\S+@\S+\.\S+$/.test(row.email))
    return fail("VALIDATION", "Email chưa đúng định dạng");
  // mã số thuế để trống thì lưu null như dữ liệu cũ
  const data = { ...row, tax_code: row.tax_code || null };
  const sb = await supabaseServer();
  const id = str(fd, "id");
  if (id) {
    const { error } = await sb.from("suppliers").update(data).eq("id", id);
    if (error) return dbFail(error);
    refresh(`/nha-cung-cap/${id}`, "/don-dat-hang");
    return ok(null);
  }
  const { data: ins, error } = await sb.from("suppliers").insert(data).select("id").single();
  if (error) return dbFail(error);
  refresh();
  redirect(`/nha-cung-cap/${ins.id}`);
}

export async function deleteSupplier(id: string): Promise<ActionResult<null>> {
  const sb = await supabaseServer();
  const { error } = await sb.from("suppliers").delete().eq("id", id);
  if (error) return dbFail(error);
  refresh();
  return ok(null);
}

// ---- bảng giá: vật tư NCC cung cấp ----
export async function saveOffer(_: FormState, fd: FormData): Promise<FormState> {
  const row = {
    supplier_id: str(fd, "supplier_id"),
    material_id: str(fd, "material_id"),
    unit_price: num(fd, "unit_price"),
    vat_rate: num(fd, "vat_rate"),
    note: str(fd, "note") || null,
  };
  if (!row.supplier_id || !row.material_id)
    return fail("VALIDATION", "Chọn nhà cung cấp và vật tư");
  if (row.unit_price != null && !(row.unit_price >= 0))
    return fail("VALIDATION", "Đơn giá phải là số không âm");
  if (row.vat_rate != null && !(row.vat_rate >= 0 && row.vat_rate < 100))
    return fail("VALIDATION", "VAT là phần trăm từ 0 đến dưới 100");
  const sb = await supabaseServer();
  // một vật tư chỉ có một dòng giá cho mỗi NCC: thêm lại thì cập nhật giá
  const { error } = await sb
    .from("supplier_materials")
    .upsert(row, { onConflict: "supplier_id,material_id" });
  if (error) return dbFail(error);
  refresh(`/nha-cung-cap/${row.supplier_id}`, `/vat-tu/${row.material_id}`);
  return ok(null);
}

export async function deleteOffer(id: string): Promise<ActionResult<null>> {
  const sb = await supabaseServer();
  const { data, error } = await sb
    .from("supplier_materials")
    .delete()
    .eq("id", id)
    .select("supplier_id, material_id")
    .single();
  if (error) return dbFail(error);
  refresh(`/nha-cung-cap/${data.supplier_id}`, `/vat-tu/${data.material_id}`);
  return ok(null);
}
