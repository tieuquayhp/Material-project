"use server";
import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { supabaseServer } from "@/lib/supabase/server";
import { fromDbError } from "./db-error";
import { fail, ok, type ActionResult } from "./result";
import type { FormState } from "./admin";

const str = (fd: FormData, k: string) => String(fd.get(k) ?? "").trim();
const roles = (fd: FormData) => Array.from(new Set(fd.getAll("roles").map(String).filter(Boolean)));
const BASE = "/quan-tri/nguoi-dung";

export async function createUser(_: FormState, fd: FormData): Promise<FormState> {
  const sb = await supabaseServer();
  // tạo tài khoản đăng nhập + hồ sơ (hàm SQL tự kiểm tra quyền admin.users)
  const { data, error } = await sb.rpc("admin_create_user", {
    p_email: str(fd, "email"),
    p_password: str(fd, "password"),
    p_full_name: str(fd, "full_name"),
    p_position: str(fd, "position"),
    p_unit: str(fd, "unit_id") || null,
    p_roles: roles(fd),
  });
  if (error) return fromDbError(error);
  revalidatePath(BASE);
  redirect(`${BASE}/${data as string}?moi=1`);
}

export async function updateUser(_: FormState, fd: FormData): Promise<FormState> {
  const sb = await supabaseServer();
  const id = str(fd, "id");
  // ghi họ tên, chức vụ, đơn vị, vai trò, trạng thái; khoá thì chặn đăng nhập
  const { error } = await sb.rpc("admin_update_user", {
    p_user: id,
    p_full_name: str(fd, "full_name"),
    p_position: str(fd, "position"),
    p_unit: str(fd, "unit_id") || null,
    p_roles: roles(fd),
    p_active: fd.get("is_active") === "on",
  });
  if (error) return fromDbError(error);
  revalidatePath(BASE);
  revalidatePath(`${BASE}/${id}`);
  return ok(null);
}

export async function resetPassword(_: FormState, fd: FormData): Promise<FormState> {
  const pw = str(fd, "password");
  if (pw.length < 8) return fail("VALIDATION", "Mật khẩu cần ít nhất 8 ký tự");
  const sb = await supabaseServer();
  const { error } = await sb.rpc("admin_set_password", { p_user: str(fd, "id"), p_password: pw });
  if (error) return fromDbError(error);
  return ok(null);
}

/** Khoá hoặc mở khoá nhanh, giữ nguyên các thông tin khác */
export async function setUserActive(id: string, active: boolean): Promise<ActionResult<null>> {
  const sb = await supabaseServer();
  const { data: p, error: e1 } = await sb
    .from("profiles")
    .select("full_name, position, unit_id, roles")
    .eq("id", id)
    .single();
  if (e1 || !p) return fromDbError(e1);
  const { error } = await sb.rpc("admin_update_user", {
    p_user: id,
    p_full_name: p.full_name,
    p_position: p.position,
    p_unit: p.unit_id,
    p_roles: p.roles,
    p_active: active,
  });
  if (error) return fromDbError(error);
  revalidatePath(BASE);
  revalidatePath(`${BASE}/${id}`);
  return ok(null);
}
