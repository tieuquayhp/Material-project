"use server";
import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { supabaseServer } from "@/lib/supabase/server";
import { fromDbError } from "./db-error";
import { fail, ok, type ActionResult } from "./result";
import type { FormState } from "./admin";

const str = (fd: FormData, k: string) => String(fd.get(k) ?? "").trim();
const BASE = "/quan-tri/phan-quyen";

/** Có quyền ghi thì tự có quyền xem của cùng tính năng */
function withView(perms: string[]) {
  const set = new Set(perms);
  for (const p of perms) if (p.endsWith(".write")) set.add(p.replace(/\.write$/, ".view"));
  return Array.from(set);
}

export async function saveRole(_: FormState, fd: FormData): Promise<FormState> {
  const sb = await supabaseServer();
  const isNew = fd.get("is_new") === "1";
  const code = str(fd, "code").toLowerCase();
  const row = {
    name: str(fd, "name"),
    description: str(fd, "description"),
    permissions: withView(fd.getAll("permissions").map(String)),
  };
  if (!row.name) return fail("VALIDATION", "Cần nhập tên vai trò");
  if (isNew && !/^[a-z][a-z0-9_]{1,39}$/.test(code))
    return fail("VALIDATION", "Mã vai trò gồm chữ thường không dấu, số hoặc dấu gạch dưới, bắt đầu bằng chữ, 2–40 ký tự");
  // ghi vai trò (RLS: cần quyền admin.roles; trigger kiểm tra quyền hợp lệ)
  const { error } = isNew
    ? await sb.from("app_roles").insert({ code, ...row })
    : await sb.from("app_roles").update(row).eq("code", code);
  if (error) return error.code === "23505" ? fail("DUPLICATE_NAME", "Mã vai trò đã tồn tại") : fromDbError(error);
  revalidatePath(BASE);
  revalidatePath(`${BASE}/${code}`);
  if (isNew) redirect(`${BASE}/${code}`);
  return ok(null);
}

export async function deleteRole(code: string): Promise<ActionResult<null>> {
  const sb = await supabaseServer();
  // xoá vai trò tự tạo chưa gán cho ai (trigger chặn vai trò hệ thống và vai trò đang dùng)
  const { error, count } = await sb.from("app_roles").delete({ count: "exact" }).eq("code", code);
  if (error) return fromDbError(error);
  if (!count) return fail("NOT_ALLOWED");
  revalidatePath(BASE);
  return ok(null);
}
