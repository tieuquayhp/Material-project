"use client";
import { useMemo, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { savePurchaseOrder } from "@/lib/actions/purchase-orders";
import { linkPurchaseOrder } from "@/lib/actions/contracts";
import { formatNumber } from "@/lib/format";
import { Icon } from "@/components/icons";
import { Alert, Button, Card, Field, SectionTitle, inputCls } from "@/components/ui";
import {
  emptyLine,
  type PoFormLine,
  type PoFormRequestLine,
  type PoFormValues,
} from "@/lib/po-form-types";

export function PoForm(p: {
  id: string | null;
  initial: PoFormValues;
  request: { id: string; no: string; company: string; lines: PoFormRequestLine[] } | null;
  companies: { id: string; name: string }[];
  suppliers: { id: string; code: string | null; name: string }[];
  materials: { id: string; name: string; unit: string }[];
  /** supplierId → danh sách materialId NCC đó cung cấp */
  offers: Record<string, string[]>;
  /** "supplierId:materialId" → đơn giá trong bảng giá NCC */
  prices: Record<string, number>;
  /** hợp đồng chọn được (chỉ truyền khi người dùng xem được hợp đồng); lọc theo NCC và công ty của đơn */
  contracts?: { id: string; contract_no: string; supplier_id: string; label: string; company_ids: string[] }[];
  initialContractId?: string;
}) {
  const router = useRouter();
  const [v, setV] = useState<PoFormValues>(p.initial);
  const [lines, setLines] = useState<PoFormLine[]>(
    p.initial.lines.length ? p.initial.lines : [emptyLine()],
  );
  const [overOk, setOverOk] = useState(false);
  const [contractId, setContractId] = useState(p.initialContractId ?? "");
  const orderCompany = p.request ? null : v.companyId;
  const contractChoices = (p.contracts ?? []).filter(
    (c) =>
      c.supplier_id === v.supplierId &&
      (!orderCompany || !c.company_ids.length || c.company_ids.includes(orderCompany) || c.id === p.initialContractId),
  );
  const [err, setErr] = useState("");
  const [pending, start] = useTransition();

  const byName = useMemo(
    () => new Map(p.materials.map((m) => [m.name.trim().toLowerCase(), m])),
    [p.materials],
  );
  const reqLine = useMemo(
    () => new Map((p.request?.lines ?? []).map((l) => [l.id, l])),
    [p.request],
  );
  const offered = useMemo(() => new Set(p.offers[v.supplierId] ?? []), [p.offers, v.supplierId]);
  // vật tư NCC đang chọn có cung cấp được xếp lên đầu gợi ý
  const suggest = useMemo(
    () =>
      [...p.materials].sort(
        (a, b) =>
          Number(offered.has(b.id)) - Number(offered.has(a.id)) ||
          a.name.localeCompare(b.name, "vi"),
      ),
    [p.materials, offered],
  );

  // tổng đặt theo dòng phiếu trong đơn này, để cảnh báo vượt số duyệt
  const over = useMemo(() => {
    const sum = new Map<string, number>();
    for (const l of lines)
      if (l.requestLineId)
        sum.set(l.requestLineId, (sum.get(l.requestLineId) ?? 0) + (Number(l.qty) || 0));
    return [...sum.entries()]
      .map(([id, q]) => ({
        l: reqLine.get(id)!,
        total: q + (reqLine.get(id)?.orderedElsewhere ?? 0),
      }))
      .filter((x) => x.l && x.l.cap != null && x.total > x.l.cap);
  }, [lines, reqLine]);

  const set = (k: keyof PoFormValues, val: string) => setV((s) => ({ ...s, [k]: val }));
  const setLine = (key: string, patch: Partial<PoFormLine>) =>
    setLines((ls) => ls.map((l) => (l.key === key ? { ...l, ...patch } : l)));
  const priceOf = (materialId: string | null) => {
    const pr = materialId ? p.prices[`${v.supplierId}:${materialId}`] : undefined;
    return pr != null ? String(pr) : "";
  };
  const onName = (key: string, name: string) => {
    const m = byName.get(name.trim().toLowerCase());
    setLines((ls) =>
      ls.map((l) =>
        l.key !== key
          ? l
          : m
            ? // điền sẵn đơn giá từ bảng giá NCC nếu dòng chưa có giá
              { ...l, name, materialId: m.id, unit: m.unit, price: l.price || priceOf(m.id) }
            : { ...l, name, materialId: null },
      ),
    );
  };
  // đổi NCC: điền giá theo bảng giá NCC mới cho các dòng chưa nhập giá
  const onSupplier = (supplierId: string) => {
    setV((s) => ({ ...s, supplierId }));
    setLines((ls) =>
      ls.map((l) => {
        if (l.price || !l.materialId) return l;
        const pr = p.prices[`${supplierId}:${l.materialId}`];
        return pr != null ? { ...l, price: String(pr) } : l;
      }),
    );
  };
  const total = lines.reduce((a, l) => a + (Number(l.qty) || 0) * (Number(l.price) || 0), 0);
  const unused = (p.request?.lines ?? []).filter(
    (rl) => !lines.some((l) => l.requestLineId === rl.id),
  );
  const addFromRequest = (rl: PoFormRequestLine) =>
    setLines((ls) => [
      ...ls.filter((l) => l.name || l.qty),
      {
        ...emptyLine(),
        requestLineId: rl.id,
        materialId: rl.materialId,
        name: rl.name,
        unit: rl.unit,
        qty: rl.cap != null ? String(Math.max(0, rl.cap - rl.orderedElsewhere) || "") : "",
        price: priceOf(rl.materialId),
      },
    ]);

  function submit(e: React.FormEvent) {
    e.preventDefault();
    setErr("");
    const filled = lines.filter((l) => l.name.trim() || l.qty);
    if (!v.supplierId) return setErr("Chọn nhà cung cấp");
    if (!filled.length) return setErr("Cần ít nhất một dòng vật tư");
    const bad = filled.find((l) => !l.name.trim() || !(Number(l.qty) > 0));
    if (bad) return setErr(`Dòng “${bad.name || "chưa có tên"}” cần tên và số lượng lớn hơn 0`);
    const badPrice = filled.find((l) => l.price !== "" && !(Number(l.price) >= 0));
    if (badPrice) return setErr(`Đơn giá dòng “${badPrice.name}” phải là số không âm`);
    if (over.length && !overOk)
      return setErr("Có dòng đặt vượt số duyệt, hãy đánh dấu xác nhận đặt vượt");
    start(async () => {
      const res = await savePurchaseOrder(p.id, {
        poNo: v.poNo,
        orderDate: v.orderDate,
        expectedDate: v.expectedDate || null,
        requestId: p.request?.id ?? null,
        companyId: p.request ? null : v.companyId || null,
        supplierId: v.supplierId,
        note: v.note,
        overConfirmed: overOk,
        lines: filled.map((l) => ({
          requestLineId: l.requestLineId,
          materialId: l.materialId,
          name: l.name.trim(),
          unit: l.unit.trim(),
          qtyOrdered: Number(l.qty),
          unitPrice: l.price === "" ? null : Number(l.price),
          note: l.note,
        })),
      });
      if (!res.ok) return setErr(res.message);
      // gắn hợp đồng sau khi lưu đơn (hợp đồng phải cùng NCC, kiểm lại ở CSDL)
      const cid = contractChoices.some((c) => c.id === contractId) ? contractId : "";
      if (p.contracts && cid !== (p.initialContractId ?? "")) {
        const link = await linkPurchaseOrder(res.data.id, cid || null);
        if (!link.ok) {
          setErr(`Đã lưu đơn nhưng chưa gắn được hợp đồng: ${link.message}`);
          if (!p.id) router.push(`/don-dat-hang/${res.data.id}/sua`);
          return;
        }
      }
      router.push(`/don-dat-hang/${res.data.id}`);
      router.refresh();
    });
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-4">
      <Card>
        <SectionTitle>Thông tin đơn</SectionTitle>
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-4">
          <Field label="Số đơn" hint={p.id ? undefined : "Để trống để tự sinh (ĐH-0001…)"}>
            <input
              value={v.poNo}
              onChange={(e) => set("poNo", e.target.value)}
              className={inputCls}
            />
          </Field>
          <Field label="Ngày đặt">
            <input
              type="date"
              required
              value={v.orderDate}
              onChange={(e) => set("orderDate", e.target.value)}
              className={inputCls}
            />
          </Field>
          <Field label="Ngày giao dự kiến">
            <input
              type="date"
              value={v.expectedDate}
              onChange={(e) => set("expectedDate", e.target.value)}
              className={inputCls}
            />
          </Field>
          {p.request ? (
            <Field label="Phiếu đề nghị">
              <p className="num flex min-h-10 items-center text-sm font-semibold text-[var(--fg)]">
                {p.request.no} · {p.request.company}
              </p>
            </Field>
          ) : (
            <Field label="Công ty">
              <select
                required
                value={v.companyId}
                onChange={(e) => set("companyId", e.target.value)}
                className={inputCls}
              >
                <option value="">Chọn công ty</option>
                {p.companies.map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.name}
                  </option>
                ))}
              </select>
            </Field>
          )}
          <Field label="Nhà cung cấp" className="sm:col-span-2">
            <select
              required
              value={v.supplierId}
              onChange={(e) => onSupplier(e.target.value)}
              className={inputCls}
            >
              <option value="">Chọn nhà cung cấp</option>
              {p.suppliers.map((s) => (
                <option key={s.id} value={s.id}>
                  {s.name}
                </option>
              ))}
            </select>
          </Field>
          {p.contracts && (
            <Field
              label="Hợp đồng"
              className="sm:col-span-2"
              hint={v.supplierId && !contractChoices.length ? "NCC này chưa có hợp đồng còn dùng được" : undefined}
            >
              <select value={contractId} onChange={(e) => setContractId(e.target.value)} className={inputCls}>
                <option value="">Không gắn hợp đồng</option>
                {contractChoices.map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.label}
                  </option>
                ))}
              </select>
            </Field>
          )}
          <Field label="Ghi chú" className="sm:col-span-2">
            <input
              value={v.note}
              onChange={(e) => set("note", e.target.value)}
              className={inputCls}
            />
          </Field>
        </div>
      </Card>

      <Card flush>
        <div className="flex flex-wrap items-center justify-between gap-2 border-b border-[var(--line)] px-4 py-3">
          <h2 className="text-base font-semibold">Vật tư đặt</h2>
          {v.supplierId && offered.size > 0 && (
            <span className="text-xs text-[var(--muted)]">
              Gợi ý tên vật tư ưu tiên {formatNumber(offered.size)} vật tư NCC này cung cấp
            </span>
          )}
        </div>
        <datalist id="po-materials">
          {suggest.map((m) => (
            <option key={m.id} value={m.name}>
              {m.unit}
              {offered.has(m.id) ? " · NCC này có" : ""}
            </option>
          ))}
        </datalist>
        <ol className="divide-y divide-[var(--line)]">
          {lines.map((l, i) => {
            const rl = l.requestLineId ? reqLine.get(l.requestLineId) : null;
            return (
              <li
                key={l.key}
                className="grid grid-cols-6 gap-2 px-4 py-3 sm:grid-cols-12 sm:items-end"
              >
                <Field label={`${i + 1}. Tên vật tư`} className="col-span-6 sm:col-span-4">
                  <input
                    list="po-materials"
                    value={l.name}
                    onChange={(e) => onName(l.key, e.target.value)}
                    className={inputCls}
                  />
                </Field>
                <Field label="ĐVT" className="col-span-2 sm:col-span-1">
                  <input
                    value={l.unit}
                    onChange={(e) => setLine(l.key, { unit: e.target.value })}
                    className={inputCls}
                  />
                </Field>
                <Field label="SL đặt" className="col-span-2 sm:col-span-2">
                  <input
                    inputMode="decimal"
                    value={l.qty}
                    onChange={(e) => setLine(l.key, { qty: e.target.value.replace(",", ".") })}
                    className={`${inputCls} num text-right`}
                  />
                </Field>
                <Field label="Đơn giá" className="col-span-2 sm:col-span-2">
                  <input
                    inputMode="decimal"
                    value={l.price}
                    placeholder="chưa VAT"
                    onChange={(e) =>
                      setLine(l.key, { price: e.target.value.replace(/\s/g, "").replace(",", ".") })
                    }
                    className={`${inputCls} num text-right`}
                  />
                </Field>
                <Field label="Ghi chú" className="col-span-6 sm:col-span-2">
                  <input
                    value={l.note}
                    placeholder="vd: 25L/can"
                    onChange={(e) => setLine(l.key, { note: e.target.value })}
                    className={inputCls}
                  />
                </Field>
                <div className="col-span-6 flex items-center justify-between gap-2 sm:col-span-1 sm:justify-end">
                  {rl && (
                    <span className="num text-xs text-[var(--muted)] sm:hidden">
                      Duyệt {formatNumber(rl.cap)} · đã đặt {formatNumber(rl.orderedElsewhere)}
                    </span>
                  )}
                  <Button
                    type="button"
                    variant="ghost"
                    icon="trash"
                    className="px-2.5"
                    aria-label={`Xoá dòng ${i + 1}`}
                    onClick={() =>
                      setLines((ls) =>
                        ls.length > 1 ? ls.filter((x) => x.key !== l.key) : [emptyLine()],
                      )
                    }
                  />
                </div>
                {rl && (
                  <p className="num col-span-12 hidden text-xs text-[var(--muted)] sm:block">
                    Theo dòng {rl.lineNo} của phiếu · duyệt {formatNumber(rl.cap)} {rl.unit} · đã
                    đặt ở đơn khác {formatNumber(rl.orderedElsewhere)}
                  </p>
                )}
              </li>
            );
          })}
        </ol>
        {total > 0 && (
          <p className="num border-t border-[var(--line)] px-4 py-2 text-right text-sm">
            Thành tiền (chưa VAT): <b>{formatNumber(total)} đ</b>
          </p>
        )}
        <div className="flex flex-wrap gap-2 border-t border-[var(--line)] px-4 py-3">
          <Button type="button" icon="plus" onClick={() => setLines((ls) => [...ls, emptyLine()])}>
            Thêm dòng
          </Button>
          {unused.map((rl) => (
            <Button key={rl.id} type="button" icon="plus" onClick={() => addFromRequest(rl)}>
              {rl.lineNo}. {rl.name}
            </Button>
          ))}
        </div>
      </Card>

      {over.length > 0 && (
        <Alert tone="warn">
          <span className="block">
            Đặt vượt số duyệt:{" "}
            {over
              .map((x) => `${x.l.name} (${formatNumber(x.total)}/${formatNumber(x.l.cap)})`)
              .join("; ")}
          </span>
          <label className="mt-2 flex items-center gap-2 font-semibold">
            <input type="checkbox" checked={overOk} onChange={(e) => setOverOk(e.target.checked)} />
            Tôi xác nhận đặt vượt số duyệt
          </label>
        </Alert>
      )}
      {err && <Alert>{err}</Alert>}
      <div className="flex flex-wrap gap-2">
        <Button type="submit" variant="primary" icon="check" disabled={pending}>
          {pending ? "Đang lưu…" : p.id ? "Cập nhật đơn" : "Tạo đơn đặt hàng"}
        </Button>
        <Button type="button" onClick={() => router.back()}>
          <Icon name="left" /> Quay lại
        </Button>
      </div>
    </form>
  );
}
