import Link from "next/link";
import { supabaseServer } from "@/lib/supabase/server";
import { can, getMe } from "@/lib/data";
import { formatDate } from "@/lib/format";
import { vi } from "@/lib/i18n/vi";
import { Icon } from "@/components/icons";
import { NoAccess } from "@/components/no-access";
import { RequestTabs } from "@/components/request-tabs";
import { Alert, EmptyState, PageHeader, RowList, rowLinkCls } from "@/components/ui";

type Row = { id: string; request_date: string; form_type: keyof typeof vi.formType; company_id: string; requester_name: string };

export default async function AwaitingNumberPage() {
  const me = await getMe();
  if (!can(me, "requests.number")) return <NoAccess what="danh sách chờ vào số" />;
  const sb = await supabaseServer();
  const { data, error } = await sb.rpc("requests_awaiting_number");
  const rows = (data ?? []) as Row[];
  const { data: companies } = await sb.from("companies").select("id, name");
  const cname = new Map((companies ?? []).map((c) => [c.id, c.name]));
  return (
    <section className="flex flex-col gap-4">
      <RequestTabs />
      <PageHeader title="Chờ vào số">
        {rows.length > 0 && <span className="num text-sm text-[var(--muted)]">{rows.length} phiếu</span>}
      </PageHeader>
      {error && <Alert>{vi.errors.UNKNOWN}</Alert>}
      {rows.length === 0 ? (
        <EmptyState>Không có phiếu nào đã duyệt xong đang chờ vào số.</EmptyState>
      ) : (
        <RowList>
          {rows.map((r) => (
            <li key={r.id}>
              <Link href={`/phieu/${r.id}`} className={rowLinkCls}>
                <div className="flex min-w-0 flex-col gap-0.5">
                  <p className="flex flex-wrap items-baseline gap-x-2">
                    <span className="font-semibold">{cname.get(r.company_id)}</span>
                    <span className="text-xs text-[var(--muted)]">{vi.formType[r.form_type]} · {r.requester_name}</span>
                  </p>
                  <p className="num text-xs text-[var(--muted)]">Ngày lập {formatDate(r.request_date)}</p>
                </div>
                <span className="inline-flex shrink-0 items-center gap-1 text-sm font-semibold text-[var(--link)]">
                  Vào số <Icon name="right" />
                </span>
              </Link>
            </li>
          ))}
        </RowList>
      )}
    </section>
  );
}
