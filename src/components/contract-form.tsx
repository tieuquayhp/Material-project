"use client";
import { useMemo, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { saveContract } from "@/lib/actions/contracts";
import {
  KIND_LABEL,
  emptyContractLine,
  type ContractFormLine,
  type ContractFormValues,
  type ContractKind,
} from "@/lib/contracts";
import { Icon } from "@/components/icons";
import { Alert, Button, Card, Field, SectionTitle, inputCls } from "@/components/ui";

type Material = { id: string; code: string | null; name: string; unit: string };
const label = (m: Material) => (m.code ? `${m.code} – ${m.name}` : m.name);

/** Form lập/sửa hợp đồng NCC: thông tin chung, công ty áp dụng, danh mục vật tư (không có đơn giá) */
export function ContractForm(p: {
  id: string | null;
  initial: ContractFormValues;
  suppliers: { id: string; name: string }[];
  companies: { id: string; code: string; name: string }[];
  materials: Material[];
  /** hợp đồng gốc có thể chọn cho phụ lục (không gồm phụ lục, chưa huỷ) */
  parents: { id: string; contract_no: string; supplier_id: string }[];
  /** NCC không đổi được khi đã có đơn đặt hàng hoặc phụ lục gắn vào */
  supplierLocked?: boolean;
}) {
  const router = useRouter();
  const [v, setV] = useState<ContractFormValues>(p.initial);
  const [err, setErr] = useState("");
  const [pending, start] = useTransition();
  const byId = useMemo(() => new Map(p.materials.map((m) => [m.id, m])), [p.materials]);
  const byLabel = useMemo(() => new Map(p.materials.map((m) => [label(m).toLowerCase(), m])), [p.materials]);
  // chữ đang gõ ở ô vật tư của từng dòng (chưa khớp danh mục thì chưa có materialId)
  const [typed, setTyped] = useState<Record<string, string>>(() =>
    Object.fromEntries(p.initial.lines.map((l) => [l.key, byId.get(l.materialId) ? label(byId.get(l.materialId)!) : ""])),
  );
  const set = <K extends keyof ContractFormValues>(k: K, val: ContractFormValues[K]) => setV((s) => ({ ...s, [k]: val }));
  const setLine = (key: string, patch: Partial<ContractFormLine>) =>
    setV((s) => ({ ...s, lines: s.lines.map((l) => (l.key === key ? { ...l, ...patch } : l)) }));
  const parents = p.parents.filter((c) => c.supplier_id === v.supplierId);

  function pickMaterial(key: string, text: string) {
    setTyped((t) => ({ ...t, [key]: text }));
    const m = byLabel.get(text.trim().toLowerCase());
    setLine(key, m ? { materialId: m.id, unit: m.unit } : { materialId: "" });
  }

  function submit(e: React.FormEvent) {
    e.preventDefault();
    setErr("");
    const lines = v.lines.filter((l) => l.materialId || (typed[l.key] ?? "").trim() || l.qty.trim());
    const bad = lines.find((l) => !l.materialId);
    if (bad) return setErr(`Vật tư “${typed[bad.key] || "(trống)"}” chưa có trong danh mục — chọn từ danh sách gợi ý`);
    start(async () => {
      const res = await saveContract(p.id, { ...v, lines });
      if (!res.ok) return setErr(res.message);
      router.push(`/hop-dong/${res.data.id}`);
      router.refresh();
    });
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-4">
      <Card>
        <SectionTitle>Thông tin hợp đồng</SectionTitle>
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-3">
          <Field label="Số hợp đồng">
            <input className={inputCls} value={v.contractNo} onChange={(e) => set("contractNo", e.target.value)} required />
          </Field>
          <Field label="Loại">
            <select className={inputCls} value={v.kind} onChange={(e) => set("kind", e.target.value as ContractKind)}>
              {(Object.keys(KIND_LABEL) as ContractKind[]).map((k) => (
                <option key={k} value={k}>
                  {KIND_LABEL[k]}
                </option>
              ))}
            </select>
          </Field>
          <Field label="Nhà cung cấp" hint={p.supplierLocked ? "Đã có đơn đặt hàng hoặc phụ lục nên không đổi được" : undefined}>
            <select
              className={inputCls}
              value={v.supplierId}
              disabled={p.supplierLocked}
              onChange={(e) => setV((s) => ({ ...s, supplierId: e.target.value, parentId: "" }))}
              required
            >
              <option value="">Chọn nhà cung cấp</option>
              {p.suppliers.map((s) => (
                <option key={s.id} value={s.id}>
                  {s.name}
                </option>
              ))}
            </select>
          </Field>
          {v.kind === "appendix" && (
            <Field label="Hợp đồng gốc" hint={v.supplierId && !parents.length ? "NCC này chưa có hợp đồng gốc" : undefined}>
              <select className={inputCls} value={v.parentId} onChange={(e) => set("parentId", e.target.value)} required>
                <option value="">Chọn hợp đồng gốc</option>
                {parents.map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.contract_no}
                  </option>
                ))}
              </select>
            </Field>
          )}
          <Field label="Ngày ký">
            <input type="date" className={inputCls} value={v.signedDate} onChange={(e) => set("signedDate", e.target.value)} />
          </Field>
          <Field label="Hiệu lực từ">
            <input type="date" className={inputCls} value={v.validFrom} onChange={(e) => set("validFrom", e.target.value)} />
          </Field>
          <Field label="Hiệu lực đến" hint="Để trống nếu không thời hạn">
            <input type="date" className={inputCls} value={v.validTo} onChange={(e) => set("validTo", e.target.value)} />
          </Field>
          <Field label="Ghi chú" className="sm:col-span-2">
            <input className={inputCls} value={v.note} onChange={(e) => set("note", e.target.value)} />
          </Field>
        </div>
        <fieldset className="mt-4">
          <legend className="text-[13px] font-medium text-[var(--muted)]">
            Áp dụng cho công ty <span className="font-normal">(không chọn = mọi công ty)</span>
          </legend>
          <div className="mt-2 flex flex-wrap gap-4">
            {p.companies.map((c) => (
              <label key={c.id} className="inline-flex min-h-10 items-center gap-2 text-sm">
                <input
                  type="checkbox"
                  className="size-4"
                  checked={v.companyIds.includes(c.id)}
                  onChange={(e) =>
                    set("companyIds", e.target.checked ? [...v.companyIds, c.id] : v.companyIds.filter((x) => x !== c.id))
                  }
                />
                {c.name}
              </label>
            ))}
          </div>
        </fieldset>
      </Card>

      <Card>
        <SectionTitle aside="Khối lượng để trống = không giới hạn. Hợp đồng không lưu đơn giá.">Danh mục vật tư</SectionTitle>
        <datalist id="contract-materials">
          {p.materials.map((m) => (
            <option key={m.id} value={label(m)} />
          ))}
        </datalist>
        <div className="flex flex-col gap-2">
          {v.lines.map((l, i) => (
            <div key={l.key} className="grid grid-cols-[2rem_1fr] gap-2 sm:grid-cols-[2rem_minmax(0,1fr)_6rem_8rem_minmax(0,12rem)_auto] sm:items-end">
              <span className="num self-center text-sm text-[var(--muted)]">{i + 1}</span>
              <Field label="Vật tư">
                <input
                  className={inputCls}
                  list="contract-materials"
                  value={typed[l.key] ?? ""}
                  onChange={(e) => pickMaterial(l.key, e.target.value)}
                  aria-invalid={!!(typed[l.key] ?? "").trim() && !l.materialId}
                  placeholder="Gõ mã hoặc tên vật tư"
                />
              </Field>
              <Field label="ĐVT" className="col-start-2 sm:col-start-auto">
                <input className={inputCls} value={l.unit} onChange={(e) => setLine(l.key, { unit: e.target.value })} />
              </Field>
              <Field label="Khối lượng" className="col-start-2 sm:col-start-auto">
                <input
                  className={`${inputCls} num`}
                  inputMode="decimal"
                  value={l.qty}
                  onChange={(e) => setLine(l.key, { qty: e.target.value })}
                  placeholder="Không giới hạn"
                />
              </Field>
              <Field label="Ghi chú" className="col-start-2 sm:col-start-auto">
                <input className={inputCls} value={l.note} onChange={(e) => setLine(l.key, { note: e.target.value })} />
              </Field>
              <Button
                type="button"
                variant="ghost"
                className="col-start-2 sm:col-start-auto"
                aria-label={`Xoá dòng ${i + 1}`}
                onClick={() => setV((s) => ({ ...s, lines: s.lines.filter((x) => x.key !== l.key) }))}
              >
                <Icon name="trash" />
              </Button>
            </div>
          ))}
          <div>
            <Button type="button" icon="plus" onClick={() => setV((s) => ({ ...s, lines: [...s.lines, emptyContractLine()] }))}>
              Thêm dòng
            </Button>
          </div>
        </div>
      </Card>

      {err && <Alert>{err}</Alert>}
      <div className="flex flex-wrap justify-end gap-2">
        <Button type="button" onClick={() => router.back()}>
          Huỷ bỏ
        </Button>
        <Button type="submit" variant="primary" icon="check" disabled={pending}>
          {pending ? "Đang lưu…" : "Lưu hợp đồng"}
        </Button>
      </div>
    </form>
  );
}
