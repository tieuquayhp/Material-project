"use client";
import { useEffect, useMemo, useState } from "react";
import { useRouter } from "next/navigation";
import { saveRequest, suggestRequestNo } from "@/lib/actions/requests";
import { kgFromBars } from "@/lib/domain/steel";
import { requestWarnings, type RequestInput } from "@/lib/domain/request-schema";
import { formatNumber } from "@/lib/format";
import { vi } from "@/lib/i18n/vi";
import type { Catalog } from "@/lib/data";
import { Icon } from "@/components/icons";
import { Alert, Button, Card, Field, inputCls } from "@/components/ui";
import { emptyLine, type Line } from "./defaults";
import { optionsFor } from "./delivery";
import { LineImport } from "./line-import";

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

export function RequestForm({
  catalog,
  initial,
  lockCompany,
}: {
  catalog: Catalog;
  initial: RequestFormInitial;
  lockCompany: boolean;
}) {
  const router = useRouter();
  const [f, setF] = useState(initial);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [noTouched, setNoTouched] = useState(!!initial.id); // đã tự nhập/sửa số thì không ghi đè bằng gợi ý
  const [suggested, setSuggested] = useState("");
  const steel = f.formType === "steel";
  const set = <K extends keyof RequestFormInitial>(k: K, v: RequestFormInitial[K]) =>
    setF((x) => ({ ...x, [k]: v }));
  const setLine = (i: number, patch: Partial<Line>) =>
    setF((x) => ({ ...x, lines: x.lines.map((l, j) => (j === i ? { ...l, ...patch } : l)) }));

  // Giữ bản nháp trên máy khi mất mạng / lỡ đóng trang (chỉ cho phiếu mới)
  useEffect(() => {
    if (initial.id) return;
    try {
      const saved = localStorage.getItem(DRAFT_KEY);
      // số phiếu luôn lấy gợi ý mới, không khôi phục số cũ trong bản nháp trên máy
      if (saved) setF((x) => ({ ...x, ...JSON.parse(saved), requestNo: x.requestNo }));
    } catch {}
  }, [initial.id]);
  useEffect(() => {
    if (initial.id) return;
    try {
      localStorage.setItem(DRAFT_KEY, JSON.stringify(f));
    } catch {}
  }, [f, initial.id]);

  // Gợi ý số phiếu tiếp theo theo công ty + ngày; chỉ điền sẵn khi người dùng chưa tự nhập
  useEffect(() => {
    if (!f.companyId || !f.requestDate) return;
    let stale = false;
    suggestRequestNo(f.companyId, f.requestDate).then((res) => {
      if (stale || !res.ok) return;
      setSuggested(res.data.no);
      if (!noTouched) setF((x) => ({ ...x, requestNo: res.data.no }));
    });
    return () => {
      stale = true;
    };
  }, [f.companyId, f.requestDate, noTouched]);

  const company = catalog.companies.find((c) => c.id === f.companyId);
  const noPreview = (() => {
    const n = (f.requestNo ?? "").trim().toUpperCase();
    if (!n || !company?.number_format) return "";
    return company.number_format.replace("{n}", n).replace("{suffix}", company.number_suffix ?? "");
  })();

  const materialsByName = useMemo(
    () => new Map(catalog.materials.map((m) => [m.name.toLowerCase(), m])),
    [catalog.materials],
  );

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
    requestNo: f.requestNo ?? "",
    requestDate: f.requestDate,
    roundLabel: f.roundLabel,
    workItemId: f.workItemId || null,
    requesterName: f.requesterName,
    requesterPosition: f.requesterPosition,
    addressees: [
      "Tổng công ty Xây dựng Bạch Đằng - CTCP",
      "Ban điều hành dự án Nhà máy Nhiệt điện Long Phú 1",
    ],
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

  const warnings = requestWarnings({
    requestDate: f.requestDate,
    expectedDate: f.expectedDate || null,
  });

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
      <Card className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3">
        <h2 className="text-base font-semibold sm:col-span-2 lg:col-span-3">Thông tin chung</h2>
        <Field label="Loại phiếu">
          <select
            className={inputCls}
            value={f.formType}
            disabled={!!initial.id}
            onChange={(e) => set("formType", e.target.value as "steel" | "other")}
          >
            <option value="other">{vi.formType.other}</option>
            <option value="steel">{vi.formType.steel}</option>
          </select>
        </Field>
        <Field label="Công ty đề nghị">
          <select
            className={inputCls}
            value={f.companyId}
            disabled={lockCompany || !!initial.id}
            onChange={(e) => set("companyId", e.target.value)}
            required
          >
            <option value="">— Chọn công ty —</option>
            {catalog.companies.map((c) => (
              <option key={c.id} value={c.id}>
                {c.name}
              </option>
            ))}
          </select>
        </Field>
        <Field
          label="Số phiếu"
          hint={
            noPreview
              ? `Sẽ ghi là ${noPreview}${suggested && f.requestNo !== suggested ? ` · gợi ý: ${suggested}` : ""}`
              : "Bỏ trống để hệ thống tự cấp"
          }
        >
          <input
            className={inputCls}
            inputMode="text"
            maxLength={9}
            placeholder={suggested ? `Gợi ý: ${suggested}` : "VD: 12 hoặc 12A"}
            value={f.requestNo ?? ""}
            onChange={(e) => {
              setNoTouched(true);
              set("requestNo", e.target.value);
            }}
          />
        </Field>
        <Field label="Ngày đề nghị *">
          <input
            className={inputCls}
            type="date"
            required
            value={f.requestDate}
            onChange={(e) => set("requestDate", e.target.value)}
          />
        </Field>
        <Field label="Lần đề nghị">
          <input
            className={inputCls}
            placeholder="vd: Lần 3 - Tháng 10/2026"
            value={f.roundLabel}
            onChange={(e) => set("roundLabel", e.target.value)}
          />
        </Field>
        <Field label={steel ? "Gói thầu" : "Hạng mục"}>
          <select
            className={inputCls}
            value={f.workItemId}
            onChange={(e) => set("workItemId", e.target.value)}
          >
            <option value="">— Chọn —</option>
            {catalog.workItems.map((w) => (
              <option key={w.id} value={w.id}>
                {w.name}
              </option>
            ))}
          </select>
        </Field>
        <Field label="Người đề nghị *">
          <input
            className={inputCls}
            required
            value={f.requesterName}
            onChange={(e) => set("requesterName", e.target.value)}
          />
        </Field>
        <Field label="Chức vụ">
          <input
            className={inputCls}
            value={f.requesterPosition}
            onChange={(e) => set("requesterPosition", e.target.value)}
          />
        </Field>
        <OptionSelect
          label="Địa điểm giao hàng"
          options={optionsFor(catalog, "place", f.companyId)}
          value={f.deliveryPlace}
          onChange={(v) => set("deliveryPlace", v)}
        />
        <OptionSelect
          label="Người nhận hàng"
          options={optionsFor(catalog, "receiver", f.companyId)}
          value={f.receiverName}
          onChange={(v) => set("receiverName", v)}
        />
        <Field label={steel ? "Báo nợ cho công ty" : "Phân bổ cho công ty"}>
          <input
            className={inputCls}
            value={f.debitCompanyText}
            onChange={(e) => set("debitCompanyText", e.target.value)}
          />
        </Field>
        <Field label="Ngày cần hàng dự kiến">
          <input
            className={inputCls}
            type="date"
            value={f.expectedDate}
            onChange={(e) => set("expectedDate", e.target.value)}
          />
        </Field>
        <Field label="Ghi chú" className="sm:col-span-2 lg:col-span-3">
          <textarea
            className={inputCls}
            rows={2}
            value={f.note}
            onChange={(e) => set("note", e.target.value)}
          />
        </Field>
      </Card>

      <datalist id="materials">
        {catalog.materials
          .filter((m) => !steel || m.is_steel)
          .map((m) => (
            <option key={m.id} value={m.name} />
          ))}
      </datalist>

      <LineImport
        formType={f.formType}
        catalog={catalog}
        onAdd={(added) =>
          // bỏ các dòng còn trống rồi nối dòng từ file vào cuối
          setF((x) => {
            const kept = x.lines.filter((l) => l.name.trim() || l.qtyRequested.trim());
            return { ...x, lines: kept.length || added.length ? [...kept, ...added] : x.lines };
          })
        }
      />

      <div className="flex items-center justify-between pt-2">
        <h2 className="text-base font-semibold">Dòng vật tư</h2>
        <span className="num text-sm text-[var(--muted)]">{f.lines.length} dòng</span>
      </div>
      {f.lines.map((l, i) => {
        const kg = steel
          ? kgFromBarsSafe(num(l.qtyRequested), num(l.barLengthM), num(l.unitWeight))
          : null;
        return (
          <Card key={i} className="grid grid-cols-2 gap-3 sm:grid-cols-6">
            <div className="col-span-2 flex items-center justify-between gap-2 sm:col-span-6">
              <span className="num inline-flex items-center gap-2 text-sm font-semibold">
                <span className="grid size-6 place-items-center rounded-full bg-[var(--accent-soft)] text-xs text-[var(--accent)]">
                  {i + 1}
                </span>
                Dòng {i + 1}
              </span>
              <button
                type="button"
                disabled={f.lines.length === 1}
                onClick={() => setF((x) => ({ ...x, lines: x.lines.filter((_, j) => j !== i) }))}
                className="inline-flex min-h-10 items-center gap-1.5 rounded-lg px-3 text-sm font-medium text-[var(--danger)] transition-colors hover:bg-[var(--danger)]/10 disabled:pointer-events-none disabled:opacity-40"
              >
                <Icon name="trash" /> Xoá dòng
              </button>
            </div>
            <Field label="Tên vật tư *" className="col-span-2 sm:col-span-3">
              <input
                className={inputCls}
                list="materials"
                value={l.name}
                onChange={(e) => pickMaterial(i, e.target.value)}
              />
            </Field>
            {!steel && (
              <Field label="ĐVT *">
                <input
                  className={inputCls}
                  value={l.unit}
                  onChange={(e) => setLine(i, { unit: e.target.value })}
                />
              </Field>
            )}
            <Field label={steel ? "Số cây yêu cầu *" : "Số lượng *"}>
              <input
                className={inputCls}
                inputMode="decimal"
                value={l.qtyRequested}
                onChange={(e) => setLine(i, { qtyRequested: e.target.value })}
              />
            </Field>
            {steel && (
              <>
                <Field label="Dài cây (m)">
                  <input
                    className={inputCls}
                    inputMode="decimal"
                    value={l.barLengthM}
                    onChange={(e) => setLine(i, { barLengthM: e.target.value })}
                  />
                </Field>
                <Field label="Đơn trọng (kg/m)">
                  <input
                    className={inputCls}
                    inputMode="decimal"
                    value={l.unitWeight}
                    onChange={(e) => setLine(i, { unitWeight: e.target.value })}
                  />
                </Field>
                <Field label="Kg yêu cầu">
                  <input className={inputCls} value={kg == null ? "" : formatNumber(kg)} disabled />
                </Field>
                <Field label="SL thiết kế (tấn)">
                  <input
                    className={inputCls}
                    inputMode="decimal"
                    value={l.designQtyT}
                    onChange={(e) => setLine(i, { designQtyT: e.target.value })}
                  />
                </Field>
                <Field label="Tồn kho (cây)">
                  <input
                    className={inputCls}
                    inputMode="decimal"
                    value={l.stockPcs}
                    onChange={(e) => setLine(i, { stockPcs: e.target.value })}
                  />
                </Field>
                <Field label="Tồn kho (kg)">
                  <input
                    className={inputCls}
                    inputMode="decimal"
                    value={l.stockKg}
                    onChange={(e) => setLine(i, { stockKg: e.target.value })}
                  />
                </Field>
              </>
            )}
            <Field label="Nhãn hiệu, quy cách" className="col-span-2">
              <input
                className={inputCls}
                value={l.specText}
                onChange={(e) => setLine(i, { specText: e.target.value })}
              />
            </Field>
            <Field label="Mục đích sử dụng" className="col-span-2">
              <input
                className={inputCls}
                value={l.purpose}
                onChange={(e) => setLine(i, { purpose: e.target.value })}
              />
            </Field>
            <Field label="Ngày đề nghị cấp" className="col-span-2 sm:col-span-2">
              <input
                className={inputCls}
                type="date"
                value={l.neededDate}
                onChange={(e) => setLine(i, { neededDate: e.target.value })}
              />
            </Field>
          </Card>
        );
      })}
      <Button
        type="button"
        icon="plus"
        className="border-dashed"
        onClick={() =>
          setF((x) => ({
            ...x,
            lines: [
              ...x.lines,
              {
                ...emptyLine(steel),
                purpose: x.lines.at(-1)?.purpose ?? "",
                neededDate: x.lines.at(-1)?.neededDate ?? "",
              },
            ],
          }))
        }
      >
        Thêm dòng vật tư
      </Button>

      {warnings.map((w) => (
        <Alert key={w} tone="warn">
          {w}
        </Alert>
      ))}
      {error && <Alert>{error}</Alert>}
      {/* Thanh lưu luôn nằm trên thanh điều hướng dưới cùng của điện thoại */}
      <div className="sticky bottom-[var(--tabbar-h)] z-10 -mx-4 flex items-center justify-end gap-2 border-t border-[var(--line)] bg-[var(--surface)]/95 px-4 py-3 backdrop-blur sm:bottom-4 sm:mx-0 sm:rounded-xl sm:border sm:shadow-lg">
        {!initial.id && (
          <span className="mr-auto hidden text-xs text-[var(--muted)] sm:block">
            Bản nháp được giữ trên máy này cho tới khi lưu
          </span>
        )}
        <Button type="button" onClick={() => router.back()}>
          Huỷ
        </Button>
        <Button type="submit" variant="primary" disabled={busy} aria-busy={busy}>
          {busy ? "Đang lưu…" : "Lưu nháp"}
        </Button>
      </div>
    </form>
  );
}

function OptionSelect({
  label,
  options,
  value,
  onChange,
}: {
  label: string;
  options: { id: string; value: string }[];
  value: string;
  onChange: (v: string) => void;
}) {
  // chưa cấu hình trong Quản trị thì vẫn cho gõ tay
  if (!options.length)
    return (
      <Field label={label} hint="Quản trị chưa cấu hình danh sách, đang nhập tay">
        <input className={inputCls} value={value} onChange={(e) => onChange(e.target.value)} />
      </Field>
    );
  const known = options.some((o) => o.value === value);
  return (
    <Field label={label}>
      <select className={inputCls} value={value} onChange={(e) => onChange(e.target.value)}>
        <option value="">— Chọn —</option>
        {options.map((o) => (
          <option key={o.id} value={o.value}>
            {o.value}
          </option>
        ))}
        {/* giá trị cũ không còn trong danh sách vẫn giữ để không mất dữ liệu */}
        {value && !known && <option value={value}>{value} (không còn trong danh sách)</option>}
      </select>
    </Field>
  );
}

function kgFromBarsSafe(b: number | null, l: number | null, w: number | null) {
  try {
    return kgFromBars(b, l, w);
  } catch {
    return null;
  }
}
