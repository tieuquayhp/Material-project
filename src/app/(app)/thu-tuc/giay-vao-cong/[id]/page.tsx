import { notFound } from "next/navigation";
import { can, canWriteFor, getMe } from "@/lib/data";
import { NoAccess } from "@/components/no-access";
import { loadGatePass } from "@/lib/gate-pass-data";
import { gateStatusDot } from "@/lib/gate-pass-types";
import { formatDate, formatNumber } from "@/lib/format";
import { vi } from "@/lib/i18n/vi";
import { GatePassActions } from "@/components/gate-pass-actions";
import { ThuTucTabs } from "@/components/thu-tuc-tabs";
import { Alert, Card, PageHeader, SectionTitle, StatusBadge } from "@/components/ui";

const th = "px-2 py-2 font-medium first:pl-4 last:pr-4";
const td = "px-2 py-2 first:pl-4 last:pr-4";

export default async function GatePassDetailPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const [me, g] = await Promise.all([getMe(), loadGatePass(id)]);
  if (!g) notFound();
  // quyền ghi giống RPC can_write_company: người lập cùng công ty hoặc quản trị
  const writer = canWriteFor(me, "gate", g.company_id);
  const editable = g.status === "draft" || g.status === "rejected";
  const crane = g.gate_pass_vehicles.filter((v) => v.is_crane);
  const range = g.bring_in_from === g.bring_in_to ? formatDate(g.bring_in_from) : `${formatDate(g.bring_in_from)} – ${formatDate(g.bring_in_to)}`;

  const info: [string, string][] = [
    ["Công ty nhận hàng", g.companies?.name ?? ""],
    ["Ngày yêu cầu", formatDate(g.request_date)],
    ["Mang vào", `${g.bring_in_time ? `${g.bring_in_time}, ` : ""}${range}`],
    ["Cổng số", g.gate],
    ["Nhà thầu", `${g.contractor_name}${g.package_name ? ` · ${g.package_name}` : ""}`],
    ["Người yêu cầu", [g.requester_name, g.requester_position, g.requester_phone].filter(Boolean).join(" · ")],
    ["Phương tiện vận chuyển", g.transport_means],
    ["Nhà cung cấp", g.suppliers?.name ?? ""],
    ["Người lập", g.creator?.full_name ?? ""],
    ["Ghi chú nội bộ", g.note],
  ];

  if (!can(me, "gate.view")) return <NoAccess what="giấy vào cổng" />;
  return (
    <section className="flex flex-col gap-4">
      <ThuTucTabs />
      <PageHeader
        title={
          <span className="flex flex-wrap items-center gap-2">
            <span className="num break-all">{g.pass_no}</span>
            <StatusBadge status={gateStatusDot[g.status]} label={vi.gatePassStatus[g.status]} />
          </span>
        }
        back={{ href: "/thu-tuc/giay-vao-cong", label: "Giấy vào cổng" }}
      />
      <GatePassActions
        id={g.id}
        hasCrane={crane.length > 0}
        canEdit={writer && editable}
        canSubmit={writer && g.status === "draft"}
        canRecord={writer && g.status === "submitted"}
        canCancel={writer && g.status !== "cancelled"}
        canCopy={can(me, "gate.write")}
      />
      {g.status === "rejected" && g.decision_note && <Alert>CĐT không đồng ý: {g.decision_note}</Alert>}
      {crane.length > 0 && (
        <Alert tone="warn">
          Có {crane.length} xe cẩu: cần nộp kèm Visitor request và Safety induction cho lái xe, dán ảnh CCCD vào trang 2 của Visitor request.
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
        </dl>
      </Card>

      <Card flush>
        <div className="px-4 pt-4">
          <SectionTitle>Vật tư thiết bị ({g.gate_pass_items.length})</SectionTitle>
        </div>
        <div className="overflow-x-auto">
          <table className="w-full min-w-[620px] text-sm">
            <thead className="bg-[var(--surface-2)] text-left text-xs text-[var(--muted)]">
              <tr>
                <th className={th}>TT</th>
                <th className={th}>Tên vật tư thiết bị</th>
                <th className={th}>Số đăng ký</th>
                <th className={th}>Chủng loại</th>
                <th className={th}>ĐVT</th>
                <th className={`${th} text-right`}>Số lượng</th>
                <th className={th}>Ghi chú</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-[var(--line)]">
              {g.gate_pass_items.map((x) => (
                <tr key={x.line_no}>
                  <td className={`${td} num`}>{x.line_no}</td>
                  <td className={`${td} font-medium`}>{x.name}</td>
                  <td className={td}>{x.register_no}</td>
                  <td className={td}>{x.item_type}</td>
                  <td className={td}>{x.unit}</td>
                  <td className={`${td} num text-right`}>{formatNumber(x.qty)}</td>
                  <td className={td}>{x.remark}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </Card>

      {g.gate_pass_vehicles.length > 0 && (
        <Card flush>
          <div className="px-4 pt-4">
            <SectionTitle>Xe và lái xe ({g.gate_pass_vehicles.length})</SectionTitle>
          </div>
          <div className="overflow-x-auto">
            <table className="w-full min-w-[620px] text-sm">
              <thead className="bg-[var(--surface-2)] text-left text-xs text-[var(--muted)]">
                <tr>
                  <th className={th}>Biển số</th>
                  <th className={th}>Loại xe</th>
                  <th className={th}>Lái xe</th>
                  <th className={th}>CCCD</th>
                  <th className={th}>Nơi ở · SĐT</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-[var(--line)]">
                {g.gate_pass_vehicles.map((x) => (
                  <tr key={x.line_no}>
                    <td className={`${td} num font-medium whitespace-nowrap`}>
                      {x.plate_no}
                      {x.is_crane && (
                        <span className="ml-2 rounded bg-amber-500/15 px-1.5 py-0.5 text-[11px] font-semibold text-amber-800 dark:text-amber-300">
                          Xe cẩu
                        </span>
                      )}
                    </td>
                    <td className={td}>{x.vehicle_type}</td>
                    <td className={td}>{x.driver_name}</td>
                    <td className={`${td} num`}>{x.driver_id_number}</td>
                    <td className={td}>{[x.driver_address, x.driver_phone].filter(Boolean).join(" · ")}</td>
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
