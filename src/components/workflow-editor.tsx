"use client";
import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { deactivateWorkflow, saveWorkflow, type StepInput } from "@/lib/actions/admin";
import { Alert, Button, Card, Field, inputCls } from "@/components/ui";
import { SIGNATURE_LABELS } from "@/lib/pdf/signatures";

type Opt = { id: string; name: string };
type Step = Required<StepInput> & { who: "same" | "unit" | "user" };
export type WorkflowView = {
  id: string | null;
  companyId: string | null;
  formType: "steel" | "other" | null;
  name: string;
  version: number;
  steps: Omit<Step, "who">[];
};

const SIGNATURES: [string, string][] = [
  ["", "— Không in —"],
  ...Object.entries(SIGNATURE_LABELS).map(([k, l]) => [k, `Ô ký ${l}`] as [string, string]),
];
const who = (s: Omit<Step, "who">): Step["who"] =>
  s.assignee_user_id ? "user" : s.assignee_unit_id ? "unit" : "same";
const blank = (): Step => ({
  name: "",
  assignee_user_id: "",
  assignee_unit_id: "",
  assignee_same_company: false,
  can_edit_approved_qty: false,
  comment_only: false,
  signature_key: "",
  who: "unit",
});

export function WorkflowEditor({
  wf,
  units,
  users,
  companies,
  isNew,
}: {
  wf: WorkflowView;
  units: Opt[];
  users: Opt[];
  companies: Opt[];
  isNew?: boolean;
}) {
  const router = useRouter();
  const [pending, start] = useTransition();
  const [name, setName] = useState(wf.name);
  const [companyId, setCompanyId] = useState(wf.companyId ?? "");
  const [formType, setFormType] = useState(wf.formType ?? "");
  const [steps, setSteps] = useState<Step[]>(() => wf.steps.map((s) => ({ ...s, who: who(s) })));
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const isDefault = !isNew && wf.companyId == null && wf.formType == null;

  const set = (i: number, patch: Partial<Step>) =>
    setSteps(steps.map((s, j) => (j === i ? { ...s, ...patch } : s)));
  const move = (i: number, d: number) => {
    const n = [...steps];
    [n[i], n[i + d]] = [n[i + d], n[i]];
    setSteps(n);
  };

  const save = () =>
    start(async () => {
      const payload = steps.map(({ who: w, ...s }) => ({
        ...s,
        assignee_same_company: w === "same",
        assignee_unit_id: w === "unit" ? s.assignee_unit_id : "",
        assignee_user_id: w === "user" ? s.assignee_user_id : "",
      }));
      const res = await saveWorkflow(
        companyId || null,
        (formType || null) as WorkflowView["formType"],
        name,
        payload,
      );
      setMsg(
        res.ok
          ? {
              ok: true,
              text: "Đã lưu thành phiên bản mới. Phiếu đang duyệt vẫn theo quy trình cũ.",
            }
          : { ok: false, text: res.message },
      );
      if (res.ok) router.refresh();
    });

  return (
    <Card className="flex flex-col gap-3">
      <div className="grid grid-cols-1 gap-2 sm:grid-cols-3">
        <Field label="Tên quy trình">
          <input className={inputCls} value={name} onChange={(e) => setName(e.target.value)} />
        </Field>
        <Field label="Áp dụng cho công ty">
          <select
            className={inputCls}
            value={companyId}
            disabled={!isNew}
            onChange={(e) => setCompanyId(e.target.value)}
          >
            <option value="">Mọi công ty</option>
            {companies.map((c) => (
              <option key={c.id} value={c.id}>
                {c.name}
              </option>
            ))}
          </select>
        </Field>
        <Field label="Loại phiếu">
          <select
            className={inputCls}
            value={formType}
            disabled={!isNew}
            onChange={(e) => setFormType(e.target.value)}
          >
            <option value="">Mọi loại</option>
            <option value="steel">Thép</option>
            <option value="other">Vật tư khác</option>
          </select>
        </Field>
      </div>
      {!isNew && <p className="text-xs text-[var(--muted)]">Phiên bản {wf.version}</p>}

      <ol className="flex flex-col gap-2">
        {steps.map((s, i) => (
          <li
            key={i}
            className="flex flex-col gap-3 rounded-lg border border-[var(--line)] bg-[var(--surface-2)]/40 p-3"
          >
            <div className="flex items-center gap-2">
              <span className="num grid size-7 shrink-0 place-items-center rounded-full bg-[var(--accent-soft)] text-xs font-bold text-[var(--accent)]">
                {i + 1}
              </span>
              <input
                className={inputCls}
                value={s.name}
                placeholder="Tên bước, vd Chỉ huy trưởng"
                onChange={(e) => set(i, { name: e.target.value })}
                aria-label={`Tên bước ${i + 1}`}
              />
              <Button
                type="button"
                className="px-2.5"
                icon="up"
                disabled={i === 0}
                onClick={() => move(i, -1)}
                aria-label={`Đưa bước ${i + 1} lên`}
                title="Lên"
              />
              <Button
                type="button"
                className="px-2.5"
                icon="down"
                disabled={i === steps.length - 1}
                onClick={() => move(i, 1)}
                aria-label={`Đưa bước ${i + 1} xuống`}
                title="Xuống"
              />
              <Button
                type="button"
                className="px-2.5"
                variant="danger"
                icon="trash"
                onClick={() => setSteps(steps.filter((_, j) => j !== i))}
                aria-label={`Xoá bước ${i + 1}`}
                title="Xoá bước"
              />
            </div>
            <div className="grid grid-cols-1 gap-2 sm:grid-cols-3">
              <Field label="Người duyệt">
                <select
                  className={inputCls}
                  value={s.who}
                  onChange={(e) => set(i, { who: e.target.value as Step["who"] })}
                >
                  <option value="same">Người duyệt thuộc công ty đề nghị</option>
                  <option value="unit">Người duyệt của một đơn vị</option>
                  <option value="user">Một người cụ thể</option>
                </select>
              </Field>
              {s.who === "unit" && (
                <Field label="Đơn vị">
                  <select
                    className={inputCls}
                    value={s.assignee_unit_id}
                    onChange={(e) => set(i, { assignee_unit_id: e.target.value })}
                  >
                    <option value="">— Chọn —</option>
                    {units.map((u) => (
                      <option key={u.id} value={u.id}>
                        {u.name}
                      </option>
                    ))}
                  </select>
                </Field>
              )}
              {s.who === "user" && (
                <Field label="Người">
                  <select
                    className={inputCls}
                    value={s.assignee_user_id}
                    onChange={(e) => set(i, { assignee_user_id: e.target.value })}
                  >
                    <option value="">— Chọn —</option>
                    {users.map((u) => (
                      <option key={u.id} value={u.id}>
                        {u.name}
                      </option>
                    ))}
                  </select>
                </Field>
              )}
              <Field label="Đóng dấu & in tên vào ô ký">
                <select
                  className={inputCls}
                  value={s.signature_key}
                  onChange={(e) => set(i, { signature_key: e.target.value })}
                >
                  {SIGNATURES.map(([v, l]) => (
                    <option key={v} value={v}>
                      {l}
                    </option>
                  ))}
                  {s.signature_key && !SIGNATURES.some(([v]) => v === s.signature_key) && (
                    <option value={s.signature_key}>{s.signature_key}</option>
                  )}
                </select>
              </Field>
            </div>
            <div className="flex flex-wrap gap-x-4 text-sm">
              <label className="inline-flex min-h-10 items-center gap-2">
                <input
                  type="checkbox"
                  className="size-4 accent-[var(--accent)]"
                  checked={s.can_edit_approved_qty}
                  onChange={(e) => set(i, { can_edit_approved_qty: e.target.checked })}
                />
                Được sửa số lượng duyệt
              </label>
              <label className="inline-flex min-h-10 items-center gap-2">
                <input
                  type="checkbox"
                  className="size-4 accent-[var(--accent)]"
                  checked={s.comment_only}
                  onChange={(e) => set(i, { comment_only: e.target.checked })}
                />
                Chỉ cho ý kiến
              </label>
            </div>
          </li>
        ))}
      </ol>
      <div className="flex flex-wrap items-center gap-2">
        <Button
          type="button"
          icon="plus"
          className="border-dashed"
          onClick={() => setSteps([...steps, blank()])}
        >
          Thêm bước
        </Button>
        <Button type="button" variant="primary" disabled={pending} onClick={save}>
          {pending ? "Đang lưu…" : "Lưu quy trình"}
        </Button>
        {!isNew && !isDefault && wf.id && (
          <Button
            type="button"
            variant="danger"
            disabled={pending}
            onClick={() =>
              start(async () => {
                const r = await deactivateWorkflow(wf.id!);
                setMsg(
                  r.ok
                    ? { ok: true, text: "Đã tắt, phiếu mới sẽ theo quy trình chung" }
                    : { ok: false, text: r.message },
                );
                if (r.ok) router.refresh();
              })
            }
          >
            Tắt quy trình này
          </Button>
        )}
      </div>
      {msg && <Alert tone={msg.ok ? "ok" : "error"}>{msg.text}</Alert>}
    </Card>
  );
}
