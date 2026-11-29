"use client";
import { useMemo, useState } from "react";
import type { TrackingPreview } from "@/lib/tracking/types";
import { formatNumber } from "@/lib/format";
import { Button, Card, inputCls } from "@/components/ui";

export type Option = { id: string; name: string; hint?: string };
export const FILL_LABEL: Record<string, string> = {
  address: "Địa chỉ",
  tax_code: "Mã số thuế",
  contact_name: "Người đại diện",
  contract_no: "Số hợp đồng",
};
const fold = (s: string) =>
  s.normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/[đĐ]/g, "d").toLowerCase();

/** Ô chọn có tìm kiếm (datalist) — trả id khi tên khớp đúng một mục */
function Picker({
  options,
  value,
  onChange,
  label,
  listId,
}: {
  options: Option[];
  value: string;
  onChange: (id: string) => void;
  label: string;
  listId: string;
}) {
  const byName = useMemo(() => new Map(options.map((o) => [o.name, o.id])), [options]);
  const current = options.find((o) => o.id === value)?.name ?? "";
  const [text, setText] = useState(current);
  return (
    <input
      className={inputCls}
      list={listId}
      aria-label={label}
      placeholder="Gõ để tìm trong danh mục…"
      value={text}
      onChange={(e) => {
        setText(e.target.value);
        onChange(byName.get(e.target.value) ?? "");
      }}
    />
  );
}

/** Ghép mã NCC và tên vật tư chưa khớp; chọn trường điền từ ncc_info */
export function MappingEditor({
  preview,
  suppliers,
  materials,
  busy,
  fill,
  onFill,
  makeContract,
  onMakeContract,
  onMapSuppliers,
  onMapMaterials,
}: {
  preview: TrackingPreview;
  suppliers: Option[];
  materials: Option[];
  busy: boolean;
  fill: Record<string, string[]>;
  onFill: (maNcc: string, fields: string[]) => void;
  makeContract: Record<string, boolean>;
  onMakeContract: (maNcc: string, on: boolean) => void;
  onMapSuppliers: (items: { maNcc: string; supplierId: string }[]) => void;
  onMapMaterials: (items: { maNcc: string; itemName: string; materialId: string }[]) => void;
}) {
  const [sup, setSup] = useState<Record<string, string>>(() =>
    Object.fromEntries(preview.unmatchedSuppliers.map((u) => [u.maNcc, u.suggestion?.id ?? ""])),
  );
  const [mat, setMat] = useState<Record<string, string>>({});
  const [q, setQ] = useState("");
  const matKey = (m: { maNcc: string; itemName: string }) => `${m.maNcc}|${m.itemName}`;
  const shownMaterials = preview.unmatchedMaterials.filter(
    (m) => !q || fold(`${m.maNcc} ${m.itemName}`).includes(fold(q)),
  );
  const supChosen = Object.entries(sup).filter(([, id]) => id);
  const matChosen = preview.unmatchedMaterials.filter((m) => mat[matKey(m)]);

  return (
    <div className="flex flex-col gap-4">
      <datalist id="dl-suppliers">
        {suppliers.map((s) => (
          <option key={s.id} value={s.name}>
            {s.hint}
          </option>
        ))}
      </datalist>
      <datalist id="dl-materials">
        {materials.map((m) => (
          <option key={m.id} value={m.name}>
            {m.hint}
          </option>
        ))}
      </datalist>

      {preview.unmatchedSuppliers.length > 0 && (
        <Card className="flex flex-col gap-3">
          <div>
            <p className="text-sm font-semibold">
              Mã NCC chưa ghép ({formatNumber(preview.unmatchedSuppliers.length)})
            </p>
            <p className="text-xs text-[var(--muted)]">
              Ghép một lần, các lần nạp sau tự nhớ. Mã chưa ghép vẫn nạp được, dòng sẽ đánh dấu
              &ldquo;chưa khớp&rdquo;.
            </p>
          </div>
          <ul className="flex flex-col gap-3">
            {preview.unmatchedSuppliers.map((u) => (
              <li key={u.maNcc} className="grid grid-cols-1 gap-1.5 sm:grid-cols-[12rem_1fr] sm:items-center">
                <div className="min-w-0">
                  <p className="font-semibold break-words">{u.maNcc}</p>
                  <p className="text-xs break-words text-[var(--muted)]">{u.tenNcc}</p>
                </div>
                <Picker
                  options={suppliers}
                  value={sup[u.maNcc] ?? ""}
                  onChange={(id) => setSup((s) => ({ ...s, [u.maNcc]: id }))}
                  label={`Nhà cung cấp cho mã ${u.maNcc}`}
                  listId="dl-suppliers"
                />
              </li>
            ))}
          </ul>
          <Button
            variant="primary"
            icon="check"
            className="w-fit"
            disabled={busy || !supChosen.length}
            onClick={() => onMapSuppliers(supChosen.map(([maNcc, supplierId]) => ({ maNcc, supplierId })))}
          >
            Ghép {supChosen.length ? formatNumber(supChosen.length) : ""} NCC
          </Button>
        </Card>
      )}

      {preview.unmatchedMaterials.length > 0 && (
        <Card className="flex flex-col gap-3">
          <div>
            <p className="text-sm font-semibold">
              Tên vật tư chưa khớp danh mục ({formatNumber(preview.unmatchedMaterials.length)})
            </p>
            <p className="text-xs text-[var(--muted)]">
              Không bắt buộc. Vật tư chưa khớp vẫn nạp, lũy kế chỉ cộng vào phiếu có tên trùng.
            </p>
          </div>
          {preview.unmatchedMaterials.length > 8 && (
            <input
              type="search"
              className={inputCls}
              placeholder="Lọc theo mã NCC hoặc tên vật tư…"
              aria-label="Lọc vật tư chưa khớp"
              value={q}
              onChange={(e) => setQ(e.target.value)}
            />
          )}
          <ul className="flex max-h-[28rem] flex-col gap-3 overflow-y-auto">
            {shownMaterials.map((m) => (
              <li key={matKey(m)} className="grid grid-cols-1 gap-1.5 sm:grid-cols-[1fr_1fr] sm:items-center">
                <div className="min-w-0">
                  <p className="text-sm font-medium break-words">{m.itemName}</p>
                  <p className="text-xs text-[var(--muted)]">
                    {m.maNcc} · {formatNumber(m.count)} dòng
                  </p>
                </div>
                <Picker
                  options={materials}
                  value={mat[matKey(m)] ?? ""}
                  onChange={(id) => setMat((s) => ({ ...s, [matKey(m)]: id }))}
                  label={`Vật tư trong danh mục cho ${m.itemName}`}
                  listId="dl-materials"
                />
              </li>
            ))}
          </ul>
          <Button
            variant="primary"
            icon="check"
            className="w-fit"
            disabled={busy || !matChosen.length}
            onClick={() =>
              onMapMaterials(
                matChosen.map((m) => ({ maNcc: m.maNcc, itemName: m.itemName, materialId: mat[matKey(m)] })),
              )
            }
          >
            Ghép {matChosen.length ? formatNumber(matChosen.length) : ""} vật tư
          </Button>
        </Card>
      )}

      {preview.nccInfo.length > 0 && (
        <Card className="flex flex-col gap-3">
          <div>
            <p className="text-sm font-semibold">Bổ sung thông tin NCC từ ncc_info</p>
            <p className="text-xs text-[var(--muted)]">
              Chỉ điền trường đang trống trong danh mục, không ghi đè dữ liệu đã nhập tay.
            </p>
          </div>
          <ul className="flex flex-col gap-3">
            {preview.nccInfo.map((n) => (
              <li key={n.maNcc} className="flex flex-col gap-1.5 border-t border-[var(--line)] pt-3 first:border-0 first:pt-0">
                <p className="font-semibold break-words">
                  {n.maNcc}
                  {n.values.full_name && (
                    <span className="font-normal text-[var(--muted)]"> · {n.values.full_name}</span>
                  )}
                </p>
                {!n.supplierId ? (
                  <p className="text-xs text-[var(--muted)]">Ghép mã NCC trước để bổ sung thông tin.</p>
                ) : n.fillFields.length === 0 ? (
                  <p className="text-xs text-[var(--muted)]">Không có trường trống nào cần điền.</p>
                ) : (
                  n.fillFields.map((f) => (
                    <label key={f} className="flex min-h-10 items-start gap-2 text-sm">
                      <input
                        type="checkbox"
                        className="mt-1 size-4 shrink-0"
                        checked={(fill[n.maNcc] ?? []).includes(f)}
                        onChange={(e) => {
                          const cur = fill[n.maNcc] ?? [];
                          onFill(n.maNcc, e.target.checked ? [...cur, f] : cur.filter((x) => x !== f));
                        }}
                      />
                      <span className="min-w-0 break-words">
                        <span className="text-[var(--muted)]">{FILL_LABEL[f] ?? f}:</span>{" "}
                        {n.values[f as keyof typeof n.values]}
                        {f === "contract_no" && n.values.contract_signed_date
                          ? ` (ký ${n.values.contract_signed_date.split("-").reverse().join("/")})`
                          : ""}
                      </span>
                    </label>
                  ))
                )}
                {n.createContract &&
                  (n.createContract.exists ? (
                    <p className="text-xs text-[var(--muted)]">Hợp đồng {n.createContract.contractNo} đã có trong mục Hợp đồng.</p>
                  ) : (
                    <label className="flex min-h-10 items-start gap-2 text-sm">
                      <input
                        type="checkbox"
                        className="mt-1 size-4 shrink-0"
                        checked={!!makeContract[n.maNcc]}
                        onChange={(e) => onMakeContract(n.maNcc, e.target.checked)}
                      />
                      <span className="min-w-0 break-words">
                        Tạo hợp đồng nguyên tắc <span className="num font-semibold">{n.createContract.contractNo}</span>
                        {n.createContract.signedDate ? ` (ký ${n.createContract.signedDate.split("-").reverse().join("/")})` : ""}
                        <span className="text-[var(--muted)]"> — áp dụng cho các công ty có số liệu của NCC này, chưa có danh mục vật tư</span>
                      </span>
                    </label>
                  ))}
                {n.note && (
                  <p className="rounded-md bg-amber-500/10 px-2 py-1 text-xs break-words text-amber-900 dark:text-amber-300">
                    Ghi chú trong file: {n.note}
                  </p>
                )}
              </li>
            ))}
          </ul>
        </Card>
      )}
    </div>
  );
}
