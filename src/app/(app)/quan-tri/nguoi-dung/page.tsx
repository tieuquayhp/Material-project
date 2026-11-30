import Link from "next/link";
import { supabaseServer } from "@/lib/supabase/server";
import { loadRoles } from "@/lib/roles";
import { Alert, Button, EmptyState, LinkButton, RowList, buttonCls, inputCls, rowLinkCls } from "@/components/ui";
import { Icon } from "@/components/icons";
import { AdminShell } from "../admin-guard";
import { LockedBadge, fmtTime, roleName, type UnitOpt, type UserRow } from "./shared";
import { LiveSearchForm } from "@/components/live-search-form";

export const metadata = { title: "Quản lý người dùng" };

type SP = Promise<{ q?: string; cty?: string; vt?: string; tt?: string }>;
// so khớp không dấu, không phân biệt hoa thường
const fold = (s: string) =>
  s.normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/[đĐ]/g, "d").toLowerCase();

export default async function UsersPage({ searchParams }: { searchParams: SP }) {
  const { q = "", cty = "", vt = "", tt = "" } = await searchParams;
  const sb = await supabaseServer();
  const [{ data: users, error }, { data: units }, { data: companies }, { roles, ready }] = await Promise.all([
    sb.rpc("admin_list_users"),
    sb.from("units").select("id, name, company_id").order("name"),
    sb.from("companies").select("id, name").order("code"),
    loadRoles(),
  ]);
  const all = (users ?? []) as UserRow[];
  const us = (units ?? []) as UnitOpt[];
  const unit = new Map(us.map((u) => [u.id, u]));
  const fq = fold(q.trim());
  const rows = all.filter(
    (u) =>
      (!fq || [u.full_name, u.email, u.position].some((t) => fold(t ?? "").includes(fq))) &&
      (!cty || (cty === "none" ? !u.unit_id : unit.get(u.unit_id ?? "")?.company_id === cty)) &&
      (!vt || u.roles.includes(vt)) &&
      (tt === "khoa" ? !u.is_active : tt === "tat" ? true : u.is_active),
  );
  const locked = all.filter((u) => !u.is_active).length;
  const filtered = !!(q.trim() || cty || vt || tt);

  return (
    <AdminShell
      title="Quản lý người dùng"
      perm="admin.users"
      actions={
        <LinkButton href="/quan-tri/nguoi-dung/moi" primary icon="plus">
          Thêm người dùng
        </LinkButton>
      }
    >
      {error && (
        <Alert>
          {error.message === "NOT_ALLOWED"
            ? "Bạn chưa được cấp quyền quản lý người dùng"
            : "Chưa chạy file cập nhật SQL trên Supabase"}
        </Alert>
      )}
      {!ready && (
        <Alert tone="warn">
          Chưa chạy file cập nhật SQL đợt 12 (Phân quyền) trên Supabase nên một số chức năng chưa dùng được.
        </Alert>
      )}
      <p className="text-sm text-[var(--muted)]">
        {all.length - locked} tài khoản đang hoạt động{locked ? `, ${locked} đã khoá` : ""}. Người dùng
        thuộc đơn vị của một công ty chỉ thấy chứng từ của công ty đó. Quyền của từng vai trò xem ở{" "}
        <Link href="/quan-tri/phan-quyen" className="font-semibold text-[var(--link)]">
          Phân quyền
        </Link>
        .
      </p>

      <LiveSearchForm className="grid grid-cols-1 gap-2 sm:grid-cols-[1fr_auto_auto_auto_auto]" role="search">
        <input name="q" defaultValue={q} placeholder="Tìm tên, email, chức vụ" className={inputCls} />
        <select name="cty" defaultValue={cty} className={inputCls} aria-label="Công ty">
          <option value="">Mọi công ty</option>
          {(companies ?? []).map((c) => (
            <option key={c.id} value={c.id}>
              {c.name}
            </option>
          ))}
          <option value="none">Đơn vị chung / chưa gán</option>
        </select>
        <select name="vt" defaultValue={vt} className={inputCls} aria-label="Vai trò">
          <option value="">Mọi vai trò</option>
          {roles.map((r) => (
            <option key={r.code} value={r.code}>
              {r.name}
            </option>
          ))}
        </select>
        <select name="tt" defaultValue={tt} className={inputCls} aria-label="Trạng thái">
          <option value="">Đang hoạt động</option>
          <option value="khoa">Đã khoá</option>
          <option value="tat">Tất cả</option>
        </select>
        <span className="flex gap-2">
          <Button icon="search">Lọc</Button>
          {filtered && (
            <Link href="/quan-tri/nguoi-dung" className={buttonCls("ghost")}>
              Bỏ lọc
            </Link>
          )}
        </span>
      </LiveSearchForm>

      {rows.length === 0 ? (
        <EmptyState>{filtered ? "Không có người dùng khớp bộ lọc" : "Chưa có người dùng"}</EmptyState>
      ) : (
        <RowList>
          {rows.map((u) => (
            <li key={u.id}>
              <Link href={`/quan-tri/nguoi-dung/${u.id}`} className={rowLinkCls}>
                <span className="min-w-0">
                  <span className="flex flex-wrap items-center gap-2">
                    <b className="truncate">{u.full_name || u.email}</b>
                    {u.position && <span className="text-sm text-[var(--muted)]">{u.position}</span>}
                    {!u.is_active && <LockedBadge />}
                  </span>
                  <span className="block truncate text-xs text-[var(--muted)]">
                    {u.email} · {unit.get(u.unit_id ?? "")?.name ?? "chưa gán đơn vị"}
                  </span>
                  <span className="mt-1 flex flex-wrap gap-1">
                    {u.roles.map((r) => (
                      <span
                        key={r}
                        className="rounded-full bg-[var(--accent-soft)] px-2 py-0.5 text-xs font-semibold text-[var(--accent)]"
                      >
                        {roleName(roles, r)}
                      </span>
                    ))}
                  </span>
                </span>
                <span className="flex shrink-0 items-center gap-2 text-xs text-[var(--muted)]">
                  <span className="hidden text-right sm:block">
                    Đăng nhập gần nhất
                    <br />
                    {fmtTime(u.last_sign_in_at)}
                  </span>
                  <Icon name="right" className="size-4" />
                </span>
              </Link>
            </li>
          ))}
        </RowList>
      )}
    </AdminShell>
  );
}
