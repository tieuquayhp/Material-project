import { supabaseServer } from "@/lib/supabase/server";
import { saveCompany, saveUnit, saveWorkItem } from "@/lib/actions/admin";
import { AdminForm, Check } from "@/components/admin-form";
import { Icon } from "@/components/icons";
import { Card, Field, inputCls } from "@/components/ui";
import { AdminShell } from "../admin-guard";

type Company = {
  id: string;
  code: string;
  name: string;
  number_suffix: string;
  number_aliases: string[];
  is_active: boolean;
};
type Unit = { id: string; name: string; company_id: string | null; sees_all_companies: boolean };
type WorkItem = { id: string; name: string; aliases: string[]; is_active: boolean };

function CompanyFields({ c }: { c?: Company }) {
  return (
    <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
      {c && <input type="hidden" name="id" value={c.id} />}
      <Field label="Mã">
        <input name="code" defaultValue={c?.code} required className={inputCls} />
      </Field>
      <Field label="Tên">
        <input name="name" defaultValue={c?.name} required className={inputCls} />
      </Field>
      <Field label="Hậu tố số phiếu" hint="vd 128/TV">
        <input name="number_suffix" defaultValue={c?.number_suffix} required className={inputCls} />
      </Field>
      <Field label="Hậu tố cũ (phẩy ngăn cách)">
        <input name="aliases" defaultValue={c?.number_aliases.join(", ")} className={inputCls} />
      </Field>
      <Check name="is_active" label="Đang dùng" defaultChecked={c?.is_active ?? true} />
    </div>
  );
}

function UnitFields({ u, companies }: { u?: Unit; companies: Company[] }) {
  return (
    <div className="grid grid-cols-1 gap-2 sm:grid-cols-3">
      {u && <input type="hidden" name="id" value={u.id} />}
      <Field label="Tên đơn vị">
        <input name="name" defaultValue={u?.name} required className={inputCls} />
      </Field>
      <Field label="Thuộc công ty đề nghị">
        <select name="company_id" defaultValue={u?.company_id ?? ""} className={inputCls}>
          <option value="">— Không (BDCC, BĐH, phòng TCT) —</option>
          {companies.map((c) => (
            <option key={c.id} value={c.id}>
              {c.name}
            </option>
          ))}
        </select>
      </Field>
      <Check
        name="sees_all_companies"
        label="Xem phiếu mọi công ty"
        defaultChecked={u?.sees_all_companies}
      />
    </div>
  );
}

function WorkItemFields({ w }: { w?: WorkItem }) {
  return (
    <div className="grid grid-cols-1 gap-2 sm:grid-cols-3">
      {w && <input type="hidden" name="id" value={w.id} />}
      <Field label="Tên hạng mục / gói thầu">
        <input name="name" defaultValue={w?.name} required className={inputCls} />
      </Field>
      <Field label="Tên gọi khác (phẩy ngăn cách)">
        <input name="aliases" defaultValue={w?.aliases.join(", ")} className={inputCls} />
      </Field>
      <Check name="is_active" label="Đang dùng" defaultChecked={w?.is_active ?? true} />
    </div>
  );
}

export default async function CatalogPage() {
  const sb = await supabaseServer();
  const [{ data: c }, { data: u }, { data: w }] = await Promise.all([
    sb
      .from("companies")
      .select("id, code, name, number_suffix, number_aliases, is_active")
      .order("code"),
    sb.from("units").select("id, name, company_id, sees_all_companies").order("name"),
    sb.from("work_items").select("id, name, aliases, is_active").order("name"),
  ]);
  const companies = (c ?? []) as Company[];

  const section = <T extends { id: string; name: string }>(
    title: string,
    rows: T[],
    edit: (r: T) => React.ReactNode,
    add: React.ReactNode,
    sub?: (r: T) => string,
  ) => (
    <Card className="flex flex-col">
      <h2 className="text-base font-semibold">{title}</h2>
      {rows.map((r) => (
        <details key={r.id} className="group border-t border-[var(--line)]">
          <summary className="flex min-h-11 items-center justify-between gap-2 text-sm">
            <span className="min-w-0">
              <b>{r.name}</b>
              {sub && <span className="text-[var(--muted)]"> · {sub(r)}</span>}
            </span>
            <Icon
              name="down"
              className="size-4 text-[var(--muted)] transition-transform group-open:rotate-180"
            />
          </summary>
          <div className="pb-3">{edit(r)}</div>
        </details>
      ))}
      <details className="group border-t border-[var(--line)]">
        <summary className="flex min-h-11 items-center gap-2 text-sm font-semibold text-[var(--link)]">
          <Icon name="plus" /> Thêm mới
        </summary>
        <div className="pb-1">{add}</div>
      </details>
    </Card>
  );

  return (
    <AdminShell title="Công ty, đơn vị, hạng mục" perm="admin.catalog">
      {section(
        "Công ty đề nghị",
        companies,
        (r) => (
          <AdminForm action={saveCompany}>
            <CompanyFields c={r} />
          </AdminForm>
        ),
        <AdminForm action={saveCompany} resetOnOk>
          <CompanyFields />
        </AdminForm>,
        (r) => `${r.code} · số …/${r.number_suffix}${r.is_active ? "" : " · ngừng"}`,
      )}
      {section(
        "Đơn vị người dùng",
        (u ?? []) as Unit[],
        (r) => (
          <AdminForm action={saveUnit}>
            <UnitFields u={r} companies={companies} />
          </AdminForm>
        ),
        <AdminForm action={saveUnit} resetOnOk>
          <UnitFields companies={companies} />
        </AdminForm>,
        (r) =>
          r.sees_all_companies
            ? "xem mọi công ty"
            : (companies.find((x) => x.id === r.company_id)?.name ?? ""),
      )}
      {section(
        "Hạng mục / gói thầu",
        (w ?? []) as WorkItem[],
        (r) => (
          <AdminForm action={saveWorkItem}>
            <WorkItemFields w={r} />
          </AdminForm>
        ),
        <AdminForm action={saveWorkItem} resetOnOk>
          <WorkItemFields />
        </AdminForm>,
        (r) => (r.is_active ? r.aliases.join(", ") : "ngừng dùng"),
      )}
    </AdminShell>
  );
}
