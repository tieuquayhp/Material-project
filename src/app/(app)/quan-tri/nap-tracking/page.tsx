import { supabaseServer } from "@/lib/supabase/server";
import { formatNumber } from "@/lib/format";
import { TrackingImportFlow } from "@/components/tracking-import/import-flow";
import { Alert, Card, EmptyState, SectionTitle } from "@/components/ui";
import { AdminShell } from "../admin-guard";
import { DownloadImportFile } from "./download-button";

export const metadata = { title: "Nạp tracking" };

type Imp = {
  id: number;
  status: string;
  file_name: string;
  storage_path: string | null;
  versions: Record<string, string>;
  summary: {
    debitLines?: { new: number; changed: number; unchanged: number; removed: number };
    supplyEvents?: { new: number; changed: number; unchanged: number; removed: number };
    companies?: string[];
    error?: string;
  };
  created_at: string;
  created_by: string | null;
  applied_at: string | null;
};

const STATUS: Record<string, string> = {
  applied: "Đã nạp",
  failed: "Lỗi, không ghi gì",
  discarded: "Đã huỷ",
  staged: "Đang xem trước",
};
const dt = (iso: string) =>
  new Date(iso).toLocaleString("vi-VN", { timeZone: "Asia/Ho_Chi_Minh", dateStyle: "short", timeStyle: "short" });

export default async function TrackingImportPage() {
  const sb = await supabaseServer();
  const [{ data: imps, error }, { data: sups }, { data: mats }] = await Promise.all([
    sb
      .from("tracking_imports")
      .select("id, status, file_name, storage_path, versions, summary, created_at, created_by, applied_at")
      .in("status", ["applied", "failed"])
      .order("id", { ascending: false })
      .limit(30),
    sb.from("suppliers").select("id, code, name").eq("is_active", true).order("name"),
    sb.from("materials").select("id, code, name, unit").eq("is_active", true).order("name").limit(5000),
  ]);
  const rows = (imps ?? []) as Imp[];
  const ids = Array.from(new Set(rows.map((r) => r.created_by).filter(Boolean))) as string[];
  const { data: people } = ids.length
    ? await sb.from("profiles").select("id, full_name").in("id", ids)
    : { data: [] as { id: string; full_name: string }[] };
  const who = new Map((people ?? []).map((p) => [p.id, p.full_name]));

  return (
    <AdminShell title="Nạp tracking lũy kế" perm="tracking.import">
      <p className="text-sm text-[var(--muted)]">
        Đồng bộ lần cấp hàng thứ N, dòng báo nợ (khối lượng, giá trị kỳ này/lũy kế) và lũy kế đầu kỳ từ
        thư mục <b>Du lieu luy ke</b>. Tracking là nguồn chuẩn: app chỉ đọc, không sửa file. Nạp lại
        cùng dữ liệu không tạo thay đổi.
      </p>
      <TrackingImportFlow
        suppliers={(sups ?? []).map((s) => ({ id: s.id, name: s.name, hint: s.code ?? undefined }))}
        materials={(mats ?? []).map((m) => ({
          id: m.id,
          name: m.name,
          hint: [m.code, m.unit].filter(Boolean).join(" · ") || undefined,
        }))}
      />

      <SectionTitle>Các lần nạp</SectionTitle>
      {error && <Alert>Không tải được lịch sử nạp. Kiểm tra đã chạy file SQL đợt 15 chưa.</Alert>}
      {rows.length === 0 ? (
        <EmptyState>Chưa có lần nạp nào.</EmptyState>
      ) : (
        <Card flush>
          <ul className="divide-y divide-[var(--line)]">
            {rows.map((r) => {
              const d = r.summary.debitLines;
              const e = r.summary.supplyEvents;
              return (
                <li key={r.id} className="flex flex-col gap-1 px-4 py-3 text-sm sm:flex-row sm:items-start sm:justify-between">
                  <div className="min-w-0">
                    <p className="font-semibold break-words">
                      #{r.id} · {r.file_name || "—"}{" "}
                      <span
                        className={
                          r.status === "applied"
                            ? "font-normal text-emerald-700 dark:text-emerald-300"
                            : "font-normal text-red-700 dark:text-red-300"
                        }
                      >
                        · {STATUS[r.status] ?? r.status}
                      </span>
                    </p>
                    <p className="text-xs text-[var(--muted)]">
                      {dt(r.applied_at ?? r.created_at)} · {who.get(r.created_by ?? "") || "—"}
                      {r.summary.companies?.length ? ` · ${r.summary.companies.join(", ")}` : ""}
                    </p>
                    {d && e && (
                      <p className="num text-xs">
                        Báo nợ +{formatNumber(d.new)} / ~{formatNumber(d.changed)} / −{formatNumber(d.removed)} ·
                        Lần cấp +{formatNumber(e.new)} / ~{formatNumber(e.changed)} / −{formatNumber(e.removed)}
                      </p>
                    )}
                    {r.summary.error && <p className="text-xs break-words text-red-700 dark:text-red-300">{r.summary.error}</p>}
                    <p className="text-xs break-words text-[var(--muted)]">
                      {Object.values(r.versions).filter((v) => v.startsWith("tracking_")).join(" · ")}
                    </p>
                  </div>
                  {r.storage_path && <DownloadImportFile id={r.id} />}
                </li>
              );
            })}
          </ul>
        </Card>
      )}
    </AdminShell>
  );
}
