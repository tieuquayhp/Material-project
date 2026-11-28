import { notFound } from "next/navigation";
import { can, getMe } from "@/lib/data";
import { loadGatePass } from "@/lib/gate-pass-data";
import { gateStatusDot } from "@/lib/gate-pass-types";
import { formatDate } from "@/lib/format";
import { vi } from "@/lib/i18n/vi";
import { GatePassActions } from "@/components/gate-pass-actions";
import { ThuTucTabs } from "@/components/thu-tuc-tabs";
import { Alert, Card, PageHeader, SectionTitle, StatusBadge } from "@/components/ui";

const dt = (iso: string | null) =>
  iso ? new Date(iso).toLocaleString("vi-VN", { timeZone: "Asia/Ho_Chi_Minh", dateStyle: "short", timeStyle: "short" }) : "";

export default async function GatePassDetailPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const [me, g] = await Promise.all([getMe(), loadGatePass(id)]);
  if (!g) notFound();
  const isAdmin = !!me?.roles.includes("admin");
  // quyền ghi giống RPC can_write_company: người lập cùng công ty hoặc quản trị
  const writer = isAdmin || (can(me, "requester") && me?.companyId === g.company_id);
  const editable = g.status === "draft" || g.status === "rejected";
  const today = new Date(Date.now() + 7 * 3600e3).toISOString().slice(0, 10);
  const expired = g.status === "approved" && g.valid_to < today;

  const info: [string, string][] = [
    ["Công ty", g.companies?.name ?? ""],
    ["Mục đích", vi.gatePassPurpose[g.purpose]],
    ["Hiệu lực", `${formatDate(g.valid_from)}${g.valid_to !== g.valid_from ? ` – ${formatDate(g.valid_to)}` : ""}`],
    ["Cổng vào", g.gate],
    ["Khu vực làm việc", g.work_area],
    ["Nhà cung cấp / đơn vị đi cùng", g.suppliers?.name ?? ""],
    ["Người liên hệ", [g.contact_name, g.contact_phone].filter(Boolean).join(" · ")],
    ["Người lập", `${g.creator?.full_name ?? ""} · ${dt(g.created_at)}`],
  ];

  return (
    <section className="flex flex-col gap-4">
      <ThuTucTabs />
      <PageHeader
        title={
          <span className="flex flex-wrap items-center gap-2">
            <span className="num">{g.pass_no}</span>
            <StatusBadge status={gateStatusDot[g.status]} label={vi.gatePassStatus[g.status]} />
          </span>
        }
        back={{ href: "/thu-tuc/giay-vao-cong", label: "Giấy vào cổng" }}
      />
      <GatePassActions
        id={g.id}
        canEdit={writer && editable}
        canSubmit={writer && g.status === "draft"}
        canDecide={can(me, "approver") && g.status === "submitted"}
        canCancel={writer && g.status !== "cancelled"}
        canCopy={can(me, "requester")}
      />
      {expired && <Alert tone="warn">Giấy đã hết hiệu lực từ {formatDate(g.valid_to)}. Dùng “Lập lại từ giấy này” để gia hạn.</Alert>}
      {g.status === "rejected" && g.decision_note && (
        <Alert>
          Bị trả lại bởi {g.decider?.full_name}: {g.decision_note}
        </Alert>
      )}

      <Card>
        <dl className="grid grid-cols-1 gap-x-6 gap-y-3 text-sm sm:grid-cols-2 lg:grid-cols-4">
          {info
            .filter(([, v]) => v.trim())
            .map(([k, v]) => (
              <div key={k} className="min-w-0">
                <dt className="text-xs text-[var(--muted)]">{k}</dt>
                <dd className="font-medium break-words">{v}</dd>
              </div>
            ))}
          {g.content && (
            <div className="sm:col-span-2 lg:col-span-4">
              <dt className="text-xs text-[var(--muted)]">Nội dung công việc / hàng hoá</dt>
              <dd className="whitespace-pre-line">{g.content}</dd>
            </div>
          )}
          {g.note && (
            <div className="sm:col-span-2 lg:col-span-4">
              <dt className="text-xs text-[var(--muted)]">Ghi chú</dt>
              <dd>{g.note}</dd>
            </div>
          )}
          {g.status === "approved" && (
            <div className="sm:col-span-2 lg:col-span-4">
              <dt className="text-xs text-[var(--muted)]">Duyệt</dt>
              <dd>
                {g.decider?.full_name} · {dt(g.decided_at)}
                {g.decision_note ? ` · ${g.decision_note}` : ""}
              </dd>
            </div>
          )}
        </dl>
      </Card>

      {g.gate_pass_people.length > 0 && (
        <Card flush>
          <div className="px-4 pt-4">
            <SectionTitle>Danh sách người ({g.gate_pass_people.length})</SectionTitle>
          </div>
          <div className="overflow-x-auto">
            <table className="w-full min-w-[560px] text-sm">
              <thead className="bg-[var(--surface-2)] text-left text-xs text-[var(--muted)]">
                <tr>
                  <th className="px-4 py-2 font-medium">TT</th>
                  <th className="px-2 py-2 font-medium">Họ và tên</th>
                  <th className="px-2 py-2 font-medium">Số CCCD</th>
                  <th className="px-2 py-2 font-medium">Năm sinh</th>
                  <th className="px-2 py-2 font-medium">SĐT</th>
                  <th className="px-4 py-2 font-medium">Chức danh</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-[var(--line)]">
                {g.gate_pass_people.map((x) => (
                  <tr key={x.line_no}>
                    <td className="num px-4 py-2">{x.line_no}</td>
                    <td className="px-2 py-2 font-medium">{x.full_name}</td>
                    <td className="num px-2 py-2">{x.id_number}</td>
                    <td className="num px-2 py-2">{x.birth_year ?? ""}</td>
                    <td className="num px-2 py-2">{x.phone}</td>
                    <td className="px-4 py-2">{x.job}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </Card>
      )}

      {g.gate_pass_vehicles.length > 0 && (
        <Card flush>
          <div className="px-4 pt-4">
            <SectionTitle>Danh sách xe ({g.gate_pass_vehicles.length})</SectionTitle>
          </div>
          <div className="overflow-x-auto">
            <table className="w-full min-w-[520px] text-sm">
              <thead className="bg-[var(--surface-2)] text-left text-xs text-[var(--muted)]">
                <tr>
                  <th className="px-4 py-2 font-medium">TT</th>
                  <th className="px-2 py-2 font-medium">Biển số</th>
                  <th className="px-2 py-2 font-medium">Loại xe</th>
                  <th className="px-2 py-2 font-medium">Lái xe</th>
                  <th className="px-4 py-2 font-medium">Hàng chở theo</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-[var(--line)]">
                {g.gate_pass_vehicles.map((x) => (
                  <tr key={x.line_no}>
                    <td className="num px-4 py-2">{x.line_no}</td>
                    <td className="num px-2 py-2 font-medium">{x.plate_no}</td>
                    <td className="px-2 py-2">{x.vehicle_type}</td>
                    <td className="px-2 py-2">{x.driver_name}</td>
                    <td className="px-4 py-2">{x.cargo}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </Card>
      )}
    </section>
  );
}
