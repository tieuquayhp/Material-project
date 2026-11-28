"use client";
import Link from "next/link";
import { useState } from "react";
import { deleteOffer, saveOffer } from "@/lib/actions/catalog";
import { formatNumber } from "@/lib/format";
import { AdminForm } from "@/components/admin-form";
import { ConfirmDelete } from "@/components/confirm-delete";
import { Field, inputCls } from "@/components/ui";

export type OfferRow = {
  id: string;
  /** id của phía còn lại: vật tư (trên trang NCC) hoặc NCC (trên trang vật tư) */
  otherId: string;
  otherName: string;
  otherSub: string;
  unitPrice: number | null;
  vatRate: number | null;
  note: string;
};

/** Bảng giá vật tư – NCC. side = "supplier": đang ở trang NCC, mỗi dòng là một vật tư; ngược lại. */
export function OfferEditor(p: {
  side: "supplier" | "material";
  ownerId: string;
  rows: OfferRow[];
  options: { id: string; name: string; sub: string }[];
  canEdit: boolean;
}) {
  const [q, setQ] = useState("");
  const [pick, setPick] = useState("");
  const [editing, setEditing] = useState<string | null>(null);
  const href = (id: string) => (p.side === "supplier" ? `/vat-tu/${id}` : `/nha-cung-cap/${id}`);
  const ids = (otherId: string) =>
    p.side === "supplier"
      ? { supplier_id: p.ownerId, material_id: otherId }
      : { supplier_id: otherId, material_id: p.ownerId };
  const taken = new Set(p.rows.map((r) => r.otherId));
  const byName = new Map(p.options.map((o) => [o.name.trim().toLowerCase(), o]));
  const shown = q.trim()
    ? p.rows.filter((r) => r.otherName.toLowerCase().includes(q.trim().toLowerCase()))
    : p.rows;
  const what = p.side === "supplier" ? "vật tư" : "nhà cung cấp";

  const priceFields = (r?: OfferRow) => (
    <>
      <Field label="Đơn giá (chưa VAT)">
        <input
          name="unit_price"
          inputMode="decimal"
          defaultValue={r?.unitPrice ?? ""}
          className={`${inputCls} num text-right`}
        />
      </Field>
      <Field label="VAT (%)">
        <input
          name="vat_rate"
          inputMode="decimal"
          defaultValue={r?.vatRate ?? ""}
          className={`${inputCls} num text-right`}
        />
      </Field>
      <Field label="Ghi chú" className="col-span-2 sm:col-span-1">
        <input name="note" defaultValue={r?.note ?? ""} className={inputCls} />
      </Field>
    </>
  );

  return (
    <div className="flex flex-col">
      {p.rows.length > 8 && (
        <div className="border-b border-[var(--line)] px-4 py-2">
          <input
            type="search"
            value={q}
            onChange={(e) => setQ(e.target.value)}
            placeholder={`Lọc ${what} trong bảng giá…`}
            aria-label={`Lọc ${what}`}
            className={inputCls}
          />
        </div>
      )}
      {shown.length === 0 ? (
        <p className="px-4 py-6 text-center text-sm text-[var(--muted)]">
          {p.rows.length ? "Không có dòng nào khớp." : `Chưa có ${what} nào trong bảng giá.`}
        </p>
      ) : (
        <ul className="divide-y divide-[var(--line)]">
          {shown.map((r) => (
            <li key={r.id} className="px-4 py-2.5">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <div className="min-w-0">
                  <Link
                    href={href(r.otherId)}
                    className="font-medium text-[var(--link)] underline-offset-2 hover:underline"
                  >
                    {r.otherName}
                  </Link>
                  <span className="text-xs text-[var(--muted)]">
                    {r.otherSub ? ` · ${r.otherSub}` : ""}
                    {r.note ? ` · ${r.note}` : ""}
                  </span>
                </div>
                <div className="flex items-center gap-2">
                  <span className="num text-sm">
                    {r.unitPrice != null ? `${formatNumber(r.unitPrice)} đ` : "—"}
                    {r.vatRate != null && (
                      <span className="text-[var(--muted)]"> +{formatNumber(r.vatRate)}%</span>
                    )}
                  </span>
                  {p.canEdit && (
                    <button
                      type="button"
                      onClick={() => setEditing(editing === r.id ? null : r.id)}
                      className="min-h-10 rounded-lg px-2 text-sm font-semibold text-[var(--link)] hover:bg-[var(--surface-2)]"
                    >
                      {editing === r.id ? "Đóng" : "Sửa"}
                    </button>
                  )}
                </div>
              </div>
              {p.canEdit && editing === r.id && (
                <div className="mt-2 flex flex-col gap-2">
                  <AdminForm action={saveOffer}>
                    {Object.entries(ids(r.otherId)).map(([k, v]) => (
                      <input key={k} type="hidden" name={k} value={v} />
                    ))}
                    <div className="grid grid-cols-2 gap-2 sm:grid-cols-3">{priceFields(r)}</div>
                  </AdminForm>
                  <ConfirmDelete
                    action={deleteOffer.bind(null, r.id)}
                    label="Bỏ khỏi bảng giá"
                    confirm={`Bỏ “${r.otherName}” khỏi bảng giá?`}
                  />
                </div>
              )}
            </li>
          ))}
        </ul>
      )}
      {p.canEdit && (
        <div className="border-t border-[var(--line)] px-4 py-3">
          <AdminForm action={saveOffer} submitLabel={`Thêm ${what}`} resetOnOk>
            {Object.entries(ids(pick)).map(([k, v]) => (
              <input key={k} type="hidden" name={k} value={v} />
            ))}
            <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
              <Field
                label={p.side === "supplier" ? "Vật tư" : "Nhà cung cấp"}
                className="col-span-2 sm:col-span-1"
                hint={pick && taken.has(pick) ? "Đã có, lưu sẽ cập nhật giá" : undefined}
              >
                <input
                  list={`offer-opts-${p.side}`}
                  required
                  onChange={(e) =>
                    setPick(byName.get(e.target.value.trim().toLowerCase())?.id ?? "")
                  }
                  placeholder="Gõ để tìm…"
                  className={inputCls}
                />
              </Field>
              {priceFields()}
            </div>
            <datalist id={`offer-opts-${p.side}`}>
              {p.options.map((o) => (
                <option key={o.id} value={o.name}>
                  {o.sub}
                </option>
              ))}
            </datalist>
          </AdminForm>
        </div>
      )}
    </div>
  );
}
