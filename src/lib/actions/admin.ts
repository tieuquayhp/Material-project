"use server";
import { revalidatePath } from "next/cache";
import { z } from "zod";
import { supabaseServer } from "@/lib/supabase/server";
import { fail, ok, type ActionResult } from "./result";
import { fromDbError } from "./db-error";

export type FormState = ActionResult<null> | null;

const ROLES = ["viewer", "requester", "approver", "admin"] as const;
const str = (fd: FormData, k: string) => String(fd.get(k) ?? "").trim();
const optUuid = (fd: FormData, k: string) => str(fd, k) || null;
const bool = (fd: FormData, k: string) => fd.get(k) === "on";
const roles = (fd: FormData) =>
  fd
    .getAll("roles")
    .map(String)
    .filter((r) => (ROLES as readonly string[]).includes(r));

async function done(
  error: { code?: string; message?: string } | null,
  path: string,
): Promise<FormState> {
  if (error) return error.code === "23505" ? fail("DUPLICATE_NAME") : fromDbError(error);
  revalidatePath(path);
  return ok(null);
}

// ---- người dùng ----
export async function createUser(_: FormState, fd: FormData): Promise<FormState> {
  const sb = await supabaseServer();
  const { error } = await sb.rpc("admin_create_user", {
    p_email: str(fd, "email"),
    p_password: str(fd, "password"),
    p_full_name: str(fd, "full_name"),
    p_position: str(fd, "position"),
    p_unit: optUuid(fd, "unit_id"),
    p_roles: roles(fd),
  });
  if (error) return fromDbError(error);
  revalidatePath("/quan-tri/nguoi-dung");
  return ok(null);
}

export async function updateUser(_: FormState, fd: FormData): Promise<FormState> {
  const sb = await supabaseServer();
  const id = str(fd, "id");
  // ghi hồ sơ người dùng (RLS: chỉ admin)
  const { error } = await sb
    .from("profiles")
    .update({
      full_name: str(fd, "full_name"),
      position: str(fd, "position"),
      unit_id: optUuid(fd, "unit_id"),
      roles: roles(fd).length ? roles(fd) : ["viewer"],
      is_active: bool(fd, "is_active"),
    })
    .eq("id", id);
  if (error) return done(error, "");
  const pw = str(fd, "password");
  if (pw) {
    const r = await sb.rpc("admin_set_password", { p_user: id, p_password: pw });
    if (r.error) return fromDbError(r.error);
  }
  revalidatePath("/quan-tri/nguoi-dung");
  return ok(null);
}

// ---- danh mục ----
const aliases = (fd: FormData) =>
  str(fd, "aliases")
    .split(/[,;\n]/)
    .map((s) => s.trim())
    .filter(Boolean);

export async function saveCompany(_: FormState, fd: FormData): Promise<FormState> {
  const row = {
    code: str(fd, "code").toUpperCase(),
    name: str(fd, "name"),
    number_suffix: str(fd, "number_suffix"),
    number_aliases: aliases(fd),
    is_active: bool(fd, "is_active"),
  };
  if (!row.code || !row.name || !row.number_suffix)
    return fail("VALIDATION", "Cần nhập mã, tên và hậu tố số phiếu");
  const sb = await supabaseServer();
  const id = str(fd, "id");
  const { error } = id
    ? await sb.from("companies").update(row).eq("id", id)
    : await sb.from("companies").insert(row);
  return done(error, "/quan-tri/danh-muc");
}

export async function saveUnit(_: FormState, fd: FormData): Promise<FormState> {
  const row = {
    name: str(fd, "name"),
    company_id: optUuid(fd, "company_id"),
    sees_all_companies: bool(fd, "sees_all_companies"),
  };
  if (!row.name) return fail("VALIDATION", "Cần nhập tên đơn vị");
  const sb = await supabaseServer();
  const id = str(fd, "id");
  const { error } = id
    ? await sb.from("units").update(row).eq("id", id)
    : await sb.from("units").insert(row);
  return done(error, "/quan-tri/danh-muc");
}

export async function saveWorkItem(_: FormState, fd: FormData): Promise<FormState> {
  const row = { name: str(fd, "name"), aliases: aliases(fd), is_active: bool(fd, "is_active") };
  if (!row.name) return fail("VALIDATION", "Cần nhập tên hạng mục");
  const sb = await supabaseServer();
  const id = str(fd, "id");
  const { error } = id
    ? await sb.from("work_items").update(row).eq("id", id)
    : await sb.from("work_items").insert(row);
  return done(error, "/quan-tri/danh-muc");
}

// ---- quy trình duyệt ----
const stepSchema = z
  .object({
    name: z.string().trim().min(1, "Bước nào cũng cần tên"),
    assignee_user_id: z.string().optional().default(""),
    assignee_unit_id: z.string().optional().default(""),
    assignee_same_company: z.boolean().default(false),
    can_edit_approved_qty: z.boolean().default(false),
    comment_only: z.boolean().default(false),
    signature_key: z.string().optional().default(""),
  })
  .refine(
    (s) => s.assignee_user_id || s.assignee_unit_id || s.assignee_same_company,
    'Mỗi bước cần chọn người duyệt, đơn vị duyệt, hoặc "đơn vị của công ty đề nghị"',
  );

export type StepInput = z.input<typeof stepSchema>;

export async function saveWorkflow(
  companyId: string | null,
  formType: "steel" | "other" | null,
  name: string,
  steps: StepInput[],
): Promise<ActionResult<{ id: string }>> {
  if (!name.trim()) return fail("VALIDATION", "Cần nhập tên quy trình");
  if (!steps.length) return fail("VALIDATION", "Quy trình cần ít nhất 1 bước");
  const parsed = z.array(stepSchema).safeParse(steps);
  if (!parsed.success) return fail("VALIDATION", parsed.error.issues[0]?.message);
  const sb = await supabaseServer();
  const { data, error } = await sb.rpc("save_workflow", {
    p_company: companyId,
    p_form: formType,
    p_name: name.trim(),
    p_steps: parsed.data.map((s, i) => ({
      ...s,
      step_order: i + 1,
      signature_key: s.signature_key || null,
    })),
  });
  if (error) return fromDbError(error);
  revalidatePath("/quan-tri/quy-trinh");
  return ok({ id: data as string });
}

export async function deactivateWorkflow(id: string): Promise<ActionResult<null>> {
  const sb = await supabaseServer();
  const { data: wf } = await sb
    .from("approval_workflows")
    .select("company_id, form_type")
    .eq("id", id)
    .single();
  if (wf && wf.company_id == null && wf.form_type == null)
    return fail("VALIDATION", "Không tắt được quy trình mặc định, hãy sửa nó");
  const { error } = await sb.from("approval_workflows").update({ is_active: false }).eq("id", id);
  if (error) return fromDbError(error);
  revalidatePath("/quan-tri/quy-trinh");
  return ok(null);
}

// ---- người nhận hàng, địa điểm giao hàng ----
export async function saveDeliveryOption(_: FormState, fd: FormData): Promise<FormState> {
  const kind = str(fd, "kind");
  if (kind !== "receiver" && kind !== "place") return fail("VALIDATION");
  const row = {
    kind,
    value: str(fd, "value").replace(/\s+/g, " "),
    company_id: optUuid(fd, "company_id"),
    is_default: bool(fd, "is_default"),
    is_active: bool(fd, "is_active"),
    sort_order: Number(str(fd, "sort_order") || 0) || 0,
  };
  if (!row.value) return fail("VALIDATION", kind === "place" ? "Cần nhập địa điểm" : "Cần nhập người nhận");
  const sb = await supabaseServer();
  const id = str(fd, "id");
  // mỗi công ty (hoặc dùng chung) chỉ có một mục mặc định cho mỗi loại
  if (row.is_default) {
    let q = sb.from("delivery_options").update({ is_default: false }).eq("kind", kind).eq("is_default", true);
    q = row.company_id ? q.eq("company_id", row.company_id) : q.is("company_id", null);
    if (id) q = q.neq("id", id);
    const r = await q;
    if (r.error) return fromDbError(r.error);
  }
  const { error } = id ? await sb.from("delivery_options").update(row).eq("id", id) : await sb.from("delivery_options").insert(row);
  if (!error) revalidatePath("/phieu/moi");
  return done(error, "/quan-tri/danh-muc");
}

export async function deleteDeliveryOption(id: string): Promise<ActionResult<null>> {
  const sb = await supabaseServer();
  const { error } = await sb.from("delivery_options").delete().eq("id", id);
  if (error) return fromDbError(error);
  revalidatePath("/quan-tri/danh-muc");
  return ok(null);
}
