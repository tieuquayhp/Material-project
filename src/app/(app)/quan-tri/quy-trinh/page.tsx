import { supabaseServer } from "@/lib/supabase/server";
import { WorkflowEditor, type WorkflowView } from "@/components/workflow-editor";
import { Icon } from "@/components/icons";
import { AdminShell } from "../admin-guard";

type Wf = {
  id: string;
  company_id: string | null;
  form_type: "steel" | "other" | null;
  name: string;
  version: number;
  approval_steps: (WorkflowView["steps"][number] & {
    step_order: number;
    assignee_user_id: string | null;
    assignee_unit_id: string | null;
    signature_key: string | null;
  })[];
};

export default async function WorkflowsPage() {
  const sb = await supabaseServer();
  const [{ data: wfs }, { data: units }, { data: users }, { data: companies }, { data: roles }] = await Promise.all([
    sb
      .from("approval_workflows")
      .select("id, company_id, form_type, name, version, approval_steps(*)")
      .eq("is_active", true),
    sb.from("units").select("id, name").order("name"),
    sb.from("profiles").select("id, full_name, roles").eq("is_active", true).order("full_name"),
    sb.from("companies").select("id, name").order("code"),
    sb.from("app_roles").select("code, permissions"),
  ]);
  // vai trò có quyền duyệt phiếu (Phân quyền); chưa chạy SQL đợt 12 thì dùng vai trò Duyệt cũ
  const approverRoles = new Set(
    roles
      ? roles.filter((r) => r.permissions.includes("requests.approve")).map((r) => r.code)
      : ["approver"],
  );
  const list = ((wfs ?? []) as Wf[]).sort(
    (a, b) => Number(!!a.company_id || !!a.form_type) - Number(!!b.company_id || !!b.form_type),
  );
  const approverOpts = (users ?? [])
    .filter((u) => (u.roles as string[]).some((r) => approverRoles.has(r)))
    .map((u) => ({ id: u.id, name: u.full_name || "(chưa có tên)" }));
  const view = (w: Wf): WorkflowView => ({
    id: w.id,
    companyId: w.company_id,
    formType: w.form_type,
    name: w.name,
    version: w.version,
    steps: [...w.approval_steps]
      .sort((a, b) => a.step_order - b.step_order)
      .map((s) => ({
        name: s.name,
        assignee_user_id: s.assignee_user_id ?? "",
        assignee_unit_id: s.assignee_unit_id ?? "",
        assignee_same_company: s.assignee_same_company,
        can_edit_approved_qty: s.can_edit_approved_qty,
        comment_only: s.comment_only,
        signature_key: s.signature_key ?? "",
      })),
  });
  const cname = new Map((companies ?? []).map((c) => [c.id, c.name]));
  const scope = (w: Wf) =>
    `${w.company_id ? cname.get(w.company_id) : "Mọi công ty"} · ${w.form_type === "steel" ? "Thép" : w.form_type === "other" ? "Vật tư khác" : "mọi loại phiếu"}`;
  const common = { units: units ?? [], users: approverOpts, companies: companies ?? [] };

  return (
    <AdminShell title="Quy trình duyệt" perm="admin.workflows">
      <p className="text-sm text-[var(--muted)]">
        Khi gửi duyệt, phiếu dùng quy trình khớp cụ thể nhất: công ty + loại phiếu, rồi công ty, rồi
        loại phiếu, cuối cùng là quy trình chung. Mỗi lần lưu tạo phiên bản mới, phiếu đang duyệt
        không bị ảnh hưởng.
      </p>
      {list.map((w) => (
        <div key={w.id} className="flex flex-col gap-1">
          <h2 className="text-base font-semibold">
            {w.name} <span className="text-sm font-normal text-[var(--muted)]">· {scope(w)}</span>
          </h2>
          <WorkflowEditor key={`${w.id}-${w.version}`} wf={view(w)} {...common} />
        </div>
      ))}
      <details>
        <summary className="inline-flex min-h-11 items-center gap-2 font-semibold text-[var(--link)]">
          <Icon name="plus" /> Thêm quy trình riêng cho một công ty hoặc loại phiếu
        </summary>
        <div className="mt-2">
          <WorkflowEditor
            isNew
            wf={{
              id: null,
              companyId: null,
              formType: null,
              name: "",
              version: 0,
              steps: list[0] ? view(list[0]).steps : [],
            }}
            {...common}
          />
        </div>
      </details>
    </AdminShell>
  );
}
