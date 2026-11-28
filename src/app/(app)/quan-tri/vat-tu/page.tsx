import Link from "next/link";
import { supabaseServer } from "@/lib/supabase/server";
import { saveMaterial } from "@/lib/actions/admin";
import { AdminForm, Check } from "@/components/admin-form";
import { Icon } from "@/components/icons";
import { Button, Card, Field, buttonCls, inputCls } from "@/components/ui";
import { AdminShell } from "../admin-guard";

type M = {
  id: string;
  code: string | null;
  name: string;
  unit: string;
  group: string | null;
  is_steel: boolean;
  steel_length_m: number | null;
  steel_unit_weight: number | null;
  is_active: boolean;
  aliases: string[];
};

function MaterialFields({ m }: { m?: M }) {
  return (
    <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
      {m && <input type="hidden" name="id" value={m.id} />}
      <Field label="Mã">
        <input name="code" defaultValue={m?.code ?? ""} className={inputCls} />
      </Field>
      <Field label="Tên vật tư" className="col-span-2 sm:col-span-1">
        <input name="name" defaultValue={m?.name} required className={inputCls} />
      </Field>
      <Field label="Đơn vị tính">
        <input name="unit" defaultValue={m?.unit} required className={inputCls} />
      </Field>
      <Field label="Nhóm" hint="VLXD, VLPT, CCDC…">
        <input name="group" defaultValue={m?.group ?? ""} className={inputCls} />
      </Field>
      <Field label="Dài cây thép (m)">
        <input
          name="steel_length_m"
          inputMode="decimal"
          defaultValue={m?.steel_length_m ?? ""}
          className={inputCls}
        />
      </Field>
      <Field label="Đơn trọng (kg/m)">
        <input
          name="steel_unit_weight"
          inputMode="decimal"
          defaultValue={m?.steel_unit_weight ?? ""}
          className={inputCls}
        />
      </Field>
      <Field
        label="Tên gọi khác"
        hint="Cách nhau bằng dấu chấm phẩy"
        className="col-span-2 sm:col-span-4"
      >
        <input name="aliases" defaultValue={m?.aliases.join("; ") ?? ""} className={inputCls} />
      </Field>
      <div className="flex flex-wrap gap-x-4">
        <Check name="is_steel" label="Là thép" defaultChecked={m?.is_steel} />
        <Check name="is_active" label="Đang dùng" defaultChecked={m?.is_active ?? true} />
      </div>
    </div>
  );
}

export default async function MaterialsPage({
  searchParams,
}: {
  searchParams: Promise<{ q?: string }>;
}) {
  const { q = "" } = await searchParams;
  const sb = await supabaseServer();
  let query = sb
    .from("materials")
    .select(
      "id, code, name, unit, group, is_steel, steel_length_m, steel_unit_weight, is_active, aliases",
      {
        count: "exact",
      },
    )
    .order("name")
    .limit(100);
  if (q.trim())
    query = query.or(
      `name.ilike.%${q.replace(/[,()]/g, " ")}%,code.ilike.%${q.replace(/[,()]/g, " ")}%`,
    );
  const { data, count } = await query;
  const rows = (data ?? []) as M[];

  return (
    <AdminShell title="Danh mục vật tư">
      <Card>
        <h2 className="mb-3 text-base font-semibold">Thêm vật tư</h2>
        <AdminForm action={saveMaterial} resetOnOk>
          <MaterialFields />
        </AdminForm>
      </Card>
      <form role="search" className="flex gap-2">
        <div className="relative min-w-0 flex-1">
          <Icon
            name="search"
            className="pointer-events-none absolute top-1/2 left-3 size-4 -translate-y-1/2 text-[var(--muted)]"
          />
          <input
            name="q"
            type="search"
            defaultValue={q}
            placeholder="Tìm tên hoặc mã vật tư"
            className={`${inputCls} pl-9`}
            aria-label="Tìm vật tư"
          />
        </div>
        <Button type="submit" variant="primary">
          Tìm
        </Button>
        {q && (
          <Link href="/quan-tri/vat-tu" className={buttonCls("ghost")}>
            Xoá
          </Link>
        )}
      </form>
      <p className="text-xs text-[var(--muted)]">
        {count ?? 0} vật tư{(count ?? 0) > rows.length ? `, hiện ${rows.length} đầu tiên` : ""}
      </p>
      <ul className="flex flex-col gap-2">
        {rows.map((m) => (
          <li key={m.id}>
            <Card>
              <details className="group">
                <summary className="flex min-h-10 items-center justify-between gap-2 text-sm">
                  <span className="min-w-0">
                    <b>{m.name}</b>{" "}
                    <span className="text-[var(--muted)]">
                      · {m.unit}
                      {m.code ? ` · ${m.code}` : ""}
                      {m.is_steel
                        ? ` · thép ${m.steel_length_m ?? "?"} m × ${m.steel_unit_weight ?? "?"} kg/m`
                        : ""}
                      {m.is_active ? "" : " · ngừng"}
                    </span>
                  </span>
                  <Icon
                    name="down"
                    className="size-4 text-[var(--muted)] transition-transform group-open:rotate-180"
                  />
                </summary>
                <div className="mt-3">
                  <AdminForm action={saveMaterial}>
                    <MaterialFields m={m} />
                  </AdminForm>
                </div>
              </details>
            </Card>
          </li>
        ))}
      </ul>
    </AdminShell>
  );
}
