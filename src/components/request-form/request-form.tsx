"use client";
import { useEffect, useMemo, useState } from "react";
import { useRouter } from "next/navigation";
import { saveRequest } from "@/lib/actions/requests";
import { kgFromBars } from "@/lib/domain/steel";
import { requestWarnings, type RequestInput } from "@/lib/domain/request-schema";
import { formatNumber } from "@/lib/format";
import { vi } from "@/lib/i18n/vi";
import type { Catalog } from "@/lib/data";
import { Alert, Button, Card, Field, inputCls } from "@/components/ui";
import { emptyLine, type Line } from "./defaults";

export interface RequestFormInitial {
  id?: string;
  requestNo?: string;
  formType: "steel" | "other";
  companyId: string;
  requestDate: string;
  roundLabel: string;
  workItemId: string;
  requesterName: string;
  requesterPosition: string;
  deliveryPlace: string;
  receiverName: string;
  debitCompanyText: string;
  expectedDate: string;
  note: string;
  lines: Line[];
}

const num = (s: string) => (s.trim() === "" ? null : Number(s.replace(",", ".")));
const DRAFT_KEY = "pdn-draft";

export function RequestForm({ catalog, initial, lockCompany }: { catalog: Catalog; initial: RequestFormInitial; lockCompany: boolean }) {
  const router = useRouter();
  const [f, setF] = useState(initial);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const steel = f.formType === "steel";
  const set = <K extends keyof RequestFormInitial>(k: K, v: RequestFormInitial[K]) => setF((x) => ({ ...x, [k]: v }));
  const setLine = (i: number, patch: Partial<Line>) =>
    setF((x) => ({ ...x, lines: x.lines.map((l, j) => (j === i ? { ...l, ...patch } : l)) }));

  // Giữ bản nháp trên máy khi mất mạng / lỡ đóng trang (chỉ cho phiếu mới)
  useEffect(() => {
    if (initial.id) return;
    try {
      const saved = localStorage.getItem(DRAFT_KEY);
      if (saved) setF((x) => ({ ...x, ...JSON.parse(saved) }));
    } catch {}
  }, [initial.id]);
  useEffect(() => {
    if (initial.id) return;
    try {
      localStorage.setItem(DRAFT_KEY, JSON.stringify(f));
    } catch {}
  }, [f, initial.id]);

  const materialsByName = useMemo(() => new Map(catalog.materials.map((m) => [m.name.toLowerCase(), m])), [catalog.materials]);

  function pickMaterial(i: number, name: string) {
    const m = materialsByName.get(name.trim().toLowerCase());
    if (!m) return setLine(i, { name, materialId: "" });
    setLine(i, {
      name: m.name,
      materialId: m.id,
      unit: m.unit,
      ...(steel && m.steel_length_m ? { barLengthM: String(m.steel_length_m) } : {}),
      ...(steel && m.steel_unit_weight ? { unitWeight: String(m.steel_unit_weight) } : {}),
    });
  }

  const input = (): RequestInput => ({
    formType: f.formType,
    companyId: f.companyId,
    requestDate: f.requestDate,
    roundLabel: f.roundLabel,
    workItemId: f.workItemId || null,
    requesterName: f.requesterName,
    requesterPosition: f.requesterPosition,
    addressees: ["Tổng công ty Xây dựng Bạch Đằng - CTCP", "Ban điều hành dự án Nhà máy Nhiệt điện Long Phú 1"],
    deliveryPlace: f.deliveryPlace,
    receiverName: f.receiverName,
    debitCompanyText: f.debitCompanyText,
    expectedDate: f.expectedDate || null,
    note: f.note,
    lines: f.lines
      .filter((l) => l.name.trim() || l.qtyRequested.trim())
      .map((l) => ({
        materialId: l.materialId || null,
        name: l.name,
        unit: l.unit,
        qtyRequested: num(l.qtyRequested) ?? 0,
        specText: l.specText,
        purpose: l.purpose,
        neededDate: l.neededDate || null,
        designQtyT: num(l.designQtyT),
        barLengthM: num(l.barLengthM),
        unitWeight: num(l.unitWeight),
        stockPcs: num(l.stockPcs),
        stockKg: num(l.stockKg),
      })),
  });

  const warnings = requestWarnings({ requestDate: f.requestDate, expectedDate: f.expectedDate || null });

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError("");
    const res = await saveRequest(initial.id ?? null, input());
    setBusy(false);
    if (!res.ok) return setError(res.message);
    try {
      localStorage.removeItem(DRAFT_KEY);
    } catch {}
    router.push(`/phieu/${res.data.id}`);
    router.refresh();
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-4">
      <Card className="grid grid-cols-1 gap-3 sm:grid-cols-2">
        <Field label="Loại phiếu">
          <select className={inputCls} value={f.formType} disabled={!!initial.id}
            onChange={(e) => set("formType", e.target.value as "steel" | "other")}>
            <option value="other">{vi.formType.other}</option>
            <option value="steel">{vi.formType.steel}</option>
          </select>
        </Field>
        <Field label="Công ty đề nghị">
          <select className={inputCls} value={f.companyId} disabled={lockCompany || !!initial.id} onChange={(e) => set("companyId", e.target.value)} required>
            <option value="">— Chọn công ty —</option>
            {catalog.companies.map((c) => (
              <option key={c.id} value={c.id}>{c.name}</option>
            ))}
          </select>
        </Field>
        <Field label="Số phiếu" hint={initial.requestNo ? undefined : "Tự cấp khi lưu"}>
          <input className={inputCls} value={initial.requestNo ?? "Tự động"} disabled />
        </Field>
        <Field label="Ngày đề nghị *">
          <input className={inputCls} type="date" required value={f.requestDate} onChange={(e) => set("requestDate", e.target.value)} />
        </Field>
        <Field label="Lần đề nghị">
          <input className={inputCls} placeholder="vd: Lần 3 - Tháng 10/2026" value={f.roundLabel} onChange={(e) => set("roundLabel", e.target.value)} />
        </Field>
        <Field label={steel ? "Gói thầu" : "Hạng mục"}>
          <select className={inputCls} value={f.workItemId} onChange={(e) => set("workItemId", e.target.value)}>
            <option value="">— Chọn —</option>
            {catalog.workItems.map((w) => (
              <option key={w.id} value={w.id}>{w.name}</option>
            ))}
          </select>
        </Field>
        <Field label="Người đề nghị *">
          <input className={inputCls} required value={f.requesterName} onChange={(e) => set("requesterName", e.target.value)} />
        </Field>
        <Field label="Chức vụ">
          <input className={inputCls} value={f.requesterPosition} onChange={(e) => set("requesterPosition", e.target.value)} />
        </Field>
        <Field label="Địa điểm giao hàng">
          <input className={inputCls} value={f.deliveryPlace} onChange={(e) => set("deliveryPlace", e.target.value)} />
        </Field>
        <Field label="Người nhận hàng">
          <input className={inputCls} value={f.receiverName} onChange={(e) => set("receiverName", e.target.value)} />
        </Field>
        <Field label={steel ? "Báo nợ cho công ty" : "Phân bổ cho công ty"}>
          <input className={inputCls} value={f.debitCompanyText} onChange={(e) => set("debitCompanyText", e.target.value)} />
        </Field>
        <Field label="Ngày cần hàng dự kiến">
          <input className={inputCls} type="date" value={f.expectedDate} onChange={(e) => set("expectedDate", e.target.value)} />
        </Field>
        <Field label="Ghi chú" className="sm:col-span-2">
          <textarea className={inputCls} rows={2} value={f.note} onChange={(e) => set("note", e.target.value)} />
        </Field>
      </Card>

      <datalist id="materials">
        {catalog.materials.filter((m) => !steel || m.is_steel).map((m) => (
          <option key={m.id} value={m.name} />
        ))}
      </datalist>

      <div className="flex items-center justify-between">
        <h2 className="text-base font-bold">Dòng vật tư</h2>
        <span className="text-xs text-[var(--muted)]">{f.lines.length} dòng</span>
      </div>
      {f.lines.map((l, i) => {
        const kg = steel ? kgFromBarsSafe(num(l.qtyRequested), num(l.barLengthM), num(l.unitWeight)) : null;
        return (
          <Card key={i} className="grid grid-cols-2 gap-3 sm:grid-cols-6">
            <Field label={`${i + 1}. Tên vật tư *`} className="col-span-2 sm:col-span-3">
              <input className={inputCls} list="materials" value={l.name} onChange={(e) => pickMaterial(i, e.target.value)} />
            </Field>
            {!steel && (
              <Field label="ĐVT *">
                <input className={inputCls} value={l.unit} onChange={(e) => setLine(i, { unit: e.target.value })} />
              </Field>
            )}
            <Field label={steel ? "Số cây yêu cầu *" : "Số lượng *"}>
              <input className={inputCls} inputMode="decimal" value={l.qtyRequested} onChange={(e) => setLine(i, { qtyRequested: e.target.value })} />
            </Field>
            {steel && (
              <>
                <Field label="Dài cây (m)">
                  <input className={inputCls} inputMode="decimal" value={l.barLengthM} onChange={(e) => setLine(i, { barLengthM: e.target.value })} />
                </Field>
                <Field label="Đơn trọng (kg/m)">
                  <input className={inputCls} inputMode="decimal" value={l.unitWeight} onChange={(e) => setLine(i, { unitWeight: e.target.value })} />
                </Field>
                <Field label="Kg yêu cầu">
                  <input className={inputCls} value={kg == null ? "" : formatNumber(kg)} disabled />
                </Field>
                <Field label="SL thiết kế (tấn)">
                  <input className={inputCls} inputMode="decimal" value={l.designQtyT} onChange={(e) => setLine(i, { designQtyT: e.target.value })} />
                </Field>
                <Field label="Tồn kho (cây)">
                  <input className={inputCls} inputMode="decimal" value={l.stockPcs} onChange={(e) => setLine(i, { stockPcs: e.target.value })} />
                </Field>
                <Field label="Tồn kho (kg)">
                  <input className={inputCls} inputMode="decimal" value={l.stockKg} onChange={(e) => setLine(i, { stockKg: e.target.value })} />
                </Field>
              </>
            )}
            <Field label="Nhãn hiệu, quy cách" className="col-span-2">
              <input className={inputCls} value={l.specText} onChange={(e) => setLine(i, { specText: e.target.value })} />
            </Field>
            <Field label="Mục đích sử dụng" className="col-span-2">
              <input className={inputCls} value={l.purpose} onChange={(e) => setLine(i, { purpose: e.target.value })} />
            </Field>
            <Field label="Ngày đề nghị cấp">
              <input className={inputCls} type="date" value={l.neededDate} onChange={(e) => setLine(i, { neededDate: e.target.value })} />
            </Field>
            <div className="col-span-2 flex items-end justify-end gap-2 sm:col-span-1">
              <Button type="button" variant="danger" disabled={f.lines.length === 1}
                onClick={() => setF((x) => ({ ...x, lines: x.lines.filter((_, j) => j !== i) }))}>
                Xoá dòng
              </Button>
            </div>
          </Card>
        );
      })}
      <Button type="button" onClick={() => setF((x) => ({ ...x, lines: [...x.lines, { ...emptyLine(steel), purpose: x.lines.at(-1)?.purpose ?? "", neededDate: x.lines.at(-1)?.neededDate ?? "" }] }))}>
        + Thêm dòng vật tư
      </Button>

      {warnings.map((w) => (
        <Alert key={w} tone="warn">{w}</Alert>
      ))}
      {error && <Alert>{error}</Alert>}
      <div className="sticky bottom-0 flex justify-end gap-2 bg-[var(--bg)] py-3">
        <Button type="button" onClick={() => router.back()}>Huỷ</Button>
        <Button type="submit" variant="primary" disabled={busy}>{busy ? "Đang lưu…" : "Lưu nháp"}</Button>
      </div>
    </form>
  );
}

function kgFromBarsSafe(b: number | null, l: number | null, w: number | null) {
  try {
    return kgFromBars(b, l, w);
  } catch {
    return null;
  }
}

