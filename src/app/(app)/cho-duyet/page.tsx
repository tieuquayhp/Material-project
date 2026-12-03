import Link from "next/link";
import { supabaseServer } from "@/lib/supabase/server";
import { formatDate } from "@/lib/format";
import { vi } from "@/lib/i18n/vi";
import { Icon } from "@/components/icons";
import { RequestTabs } from "@/components/request-tabs";
import { Alert, EmptyState, PageHeader, RowList, rowLinkCls } from "@/components/ui";

type Row = {
  id: string;
  request_no: string | null;
  request_date: string;
  form_type: keyof typeof vi.formType;
  company_id: string;
  current_step_order: number;
};

export default async function PendingPage() {
  const sb = await supabaseServer();
  const { data, error } = await sb.rpc("my_pending_requests");
  const rows = (data ?? []) as Row[];
  const { data: companies } = await sb.from("companies").select("id, name");
  const cname = new Map((companies ?? []).map((c) => [c.id, c.name]));

  return (
    <section className="flex flex-col gap-4">
      <RequestTabs />
      <PageHeader title="Chờ tôi duyệt">
        {rows.length > 0 && (
          <span className="num text-sm text-[var(--muted)]">{rows.length} phiếu</span>
        )}
      </PageHeader>
      {error && <Alert>{vi.errors.UNKNOWN}</Alert>}
      {rows.length === 0 ? (
        <EmptyState>Không có phiếu nào đang chờ bạn duyệt.</EmptyState>
      ) : (
        <RowList>
          {rows.map((r) => (
            <li key={r.id}>
              <Link href={`/phieu/${r.id}`} className={rowLinkCls}>
                <div className="flex min-w-0 flex-col gap-0.5">
                  <p className="flex flex-wrap items-baseline gap-x-2">
                    <span className="num font-semibold">{r.request_no ?? "chưa có số"}</span>
                    <span className="text-xs text-[var(--muted)]">
                      {cname.get(r.company_id)} · {vi.formType[r.form_type]}
                    </span>
                  </p>
                  <p className="num text-xs text-[var(--muted)]">
                    {formatDate(r.request_date)} · Bước {r.current_step_order}
                  </p>
                </div>
                <span className="inline-flex shrink-0 items-center gap-1 text-sm font-semibold text-[var(--link)]">
                  Xem và duyệt <Icon name="right" />
                </span>
              </Link>
            </li>
          ))}
        </RowList>
      )}
    </section>
  );
}
