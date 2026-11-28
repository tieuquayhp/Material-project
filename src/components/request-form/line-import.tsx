"use client";
import { useRef, useState } from "react";
import type { ImportResult, ImportRow } from "@/lib/excel/request-import";
import type { Catalog } from "@/lib/data";
import { formatNumber } from "@/lib/format";
import { Icon } from "@/components/icons";
import { Alert, Button, Card, buttonCls, cx, inputCls } from "@/components/ui";
import { emptyLine, type Line } from "./defaults";

const KEEP = "__keep";
const SKIP = "__skip";
const OTHER = "__other";
const HOW: Record<string, string> = {
  code: "khớp theo mã",
  name: "khớp tên",
  alias: "khớp tên gọi khác",
  loose: "khớp khi bỏ dấu",
};
const s = (v: number | null) => (v == null ? "" : String(v));

/** Tải file mẫu, đọc file đã điền, xem lại kết quả đối chiếu tên rồi mới thêm vào phiếu */
export function LineImport({
  formType,
  catalog,
  onAdd,
}: {
  formType: "steel" | "other";
  catalog: Catalog;
  onAdd: (lines: Line[]) => void;
}) {
  const steel = formType === "steel";
  const fileRef = useRef<HTMLInputElement>(null);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState("");
  const [res, setRes] = useState<ImportResult | null>(null);
  // lựa chọn cho từng dòng: id vật tư, giữ tên trong file, bỏ dòng, hoặc tìm vật tư khác
  const [pick, setPick] = useState<Record<number, string>>({});
  const [other, setOther] = useState<Record<number, string>>({});
  const byId = new Map(catalog.materials.map((m) => [m.id, m]));
  const byName = new Map(catalog.materials.map((m) => [m.name.trim().toLowerCase(), m]));

  async function upload(file: File) {
    setBusy(true);
    setErr("");
    setRes(null);
    const fd = new FormData();
    fd.append("file", file);
    const r = await fetch(`/api/phieu/nhap-vat-tu?loai=${formType}`, { method: "POST", body: fd });
    const j = await r.json().catch(() => null);
    setBusy(false);
    if (fileRef.current) fileRef.current.value = "";
    if (!r.ok || !j) return setErr(j?.message ?? "Không đọc được file");
    const data = j as ImportResult;
    if (!data.rows.length) return setErr("File không có dòng vật tư nào.");
    setRes(data);
    setPick(
      Object.fromEntries(
        data.rows.map((row) => [
          row.rowNo,
          row.problems.some((p) => !p.startsWith("Ngày")) ? SKIP : (row.materialId ?? ""),
        ]),
      ),
    );
    setOther({});
  }

  const choice = (row: ImportRow) => {
    const p = pick[row.rowNo] ?? "";
    if (p === OTHER) return byName.get((other[row.rowNo] ?? "").trim().toLowerCase())?.id ?? "";
    return p;
  };
  const rows = res?.rows ?? [];
  const pending = rows.filter((r) => !choice(r)).length;
  const toAdd = rows.filter((r) => choice(r) && choice(r) !== SKIP);

  function add() {
    onAdd(
      toAdd.map((r) => {
        const c = choice(r);
        const m = c !== KEEP ? byId.get(c) : undefined;
        return {
          ...emptyLine(steel),
          materialId: m?.id ?? "",
          name: m?.name ?? r.name,
          unit: (m && !r.unit ? m.unit : r.unit) || m?.unit || (steel ? "Cây" : ""),
          qtyRequested: s(r.qty),
          barLengthM: s(r.barLengthM ?? m?.steel_length_m ?? null) || (steel ? "11.7" : ""),
          unitWeight: s(r.unitWeight ?? m?.steel_unit_weight ?? null),
          designQtyT: s(r.designQtyT),
          stockPcs: s(r.stockPcs),
          stockKg: s(r.stockKg),
          specText: r.specText,
          purpose: r.purpose,
          neededDate: r.neededDate,
        };
      }),
    );
    setRes(null);
  }

  return (
    <Card className="flex flex-col gap-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="min-w-0">
          <h2 className="text-base font-semibold">Nhập vật tư từ file Excel</h2>
          <p className="text-xs text-[var(--muted)]">
            Tải file mẫu, chọn tên vật tư trong danh sách có sẵn của file rồi tải lên. Tên chưa khớp
            danh mục sẽ được hỏi lại trước khi thêm.
          </p>
        </div>
        <div className="flex flex-wrap gap-2">
          <a href={`/api/phieu/mau-nhap?loai=${formType}`} className={buttonCls("ghost")}>
            <Icon name="download" /> Tải file mẫu {steel ? "Thép" : ""}
          </a>
          <Button
            type="button"
            icon="upload"
            disabled={busy}
            onClick={() => fileRef.current?.click()}
          >
            {busy ? "Đang đọc…" : "Chọn file đã điền"}
          </Button>
          <input
            ref={fileRef}
            type="file"
            accept=".xlsx,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
            className="sr-only"
            aria-label="File vật tư"
            onChange={(e) => e.target.files?.[0] && upload(e.target.files[0])}
          />
        </div>
      </div>
      {err && <Alert>{err}</Alert>}
      {res && (
        <div className="flex flex-col gap-3">
          {res.warning && <Alert tone="warn">{res.warning}</Alert>}
          <p className="num text-sm" aria-live="polite">
            {rows.length} dòng trong file · {rows.filter((r) => r.materialId).length} khớp danh mục
            {pending > 0 && (
              <b className="text-amber-700 dark:text-amber-300">
                {" "}
                · {pending} dòng cần chọn vật tư
              </b>
            )}
          </p>
          <ul className="divide-y divide-[var(--line)] overflow-hidden rounded-lg border border-[var(--line)]">
            {rows.map((r) => {
              const p = pick[r.rowNo] ?? "";
              const m = r.materialId ? byId.get(r.materialId) : undefined;
              const skip = p === SKIP;
              return (
                <li
                  key={r.rowNo}
                  className={cx(
                    "grid grid-cols-1 gap-2 px-3 py-2.5 text-sm sm:grid-cols-[3rem_1fr_minmax(0,20rem)_6rem] sm:items-center",
                    skip && "opacity-60",
                    !choice(r) && "bg-amber-500/8",
                  )}
                >
                  <span className="num text-xs text-[var(--muted)]">Dòng {r.rowNo}</span>
                  <span className="min-w-0">
                    <span className="block font-medium break-words">{r.name || "—"}</span>
                    <span className="block text-xs text-[var(--muted)]">
                      {m ? (
                        <>
                          <Icon name="check" className="inline size-3.5 text-emerald-600" />{" "}
                          {HOW[r.how ?? ""]}
                          {m.name !== r.name ? `: ${m.name}` : ""}
                        </>
                      ) : r.suggestions.length ? (
                        "Chưa khớp danh mục, có tên gần giống"
                      ) : (
                        "Chưa có trong danh mục"
                      )}
                    </span>
                    {r.problems.map((x) => (
                      <span key={x} className="block text-xs text-[var(--danger)]">
                        {x}
                      </span>
                    ))}
                  </span>
                  <span className="flex min-w-0 flex-col gap-1.5">
                    <select
                      aria-label={`Vật tư cho dòng ${r.rowNo}`}
                      value={p}
                      onChange={(e) => setPick((x) => ({ ...x, [r.rowNo]: e.target.value }))}
                      className={inputCls}
                    >
                      {!r.materialId && <option value="">— Chọn vật tư —</option>}
                      {m && <option value={m.id}>{m.name}</option>}
                      {r.suggestions.map((sg) => (
                        <option key={sg.id} value={sg.id}>
                          {sg.name} ({sg.unit})
                        </option>
                      ))}
                      <option value={OTHER}>Tìm vật tư khác trong danh mục…</option>
                      <option value={KEEP}>Giữ tên trong file (vật tư ngoài danh mục)</option>
                      <option value={SKIP}>Bỏ dòng này</option>
                    </select>
                    {p === OTHER && (
                      <input
                        list="materials"
                        aria-label={`Tìm vật tư cho dòng ${r.rowNo}`}
                        placeholder="Gõ để tìm tên vật tư…"
                        value={other[r.rowNo] ?? ""}
                        onChange={(e) => setOther((x) => ({ ...x, [r.rowNo]: e.target.value }))}
                        className={inputCls}
                      />
                    )}
                  </span>
                  <span className="num text-right font-semibold">
                    {r.qty != null ? formatNumber(r.qty) : "—"}{" "}
                    <span className="font-normal text-[var(--muted)]">
                      {r.unit || (m?.unit ?? "")}
                    </span>
                  </span>
                </li>
              );
            })}
          </ul>
          <div className="flex flex-wrap items-center gap-2">
            <Button
              type="button"
              variant="primary"
              icon="plus"
              disabled={pending > 0 || !toAdd.length}
              onClick={add}
            >
              Thêm {toAdd.length} dòng vào phiếu
            </Button>
            <Button type="button" onClick={() => setRes(null)}>
              Huỷ
            </Button>
            {pending > 0 && (
              <span className="text-xs text-[var(--muted)]">
                Chọn vật tư cho các dòng tô vàng, hoặc chọn Bỏ dòng này.
              </span>
            )}
          </div>
        </div>
      )}
    </Card>
  );
}
