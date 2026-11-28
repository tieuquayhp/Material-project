"use client";
import { useMemo, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { saveGatePass } from "@/lib/actions/gate-passes";
import {
  emptyItem,
  emptyVehicle,
  itemRemark,
  type GateItem,
  type GatePassValues,
  type GateVehicle,
} from "@/lib/gate-pass-types";
import { Icon } from "@/components/icons";
import { Alert, Button, Card, Field, SectionTitle, inputCls } from "@/components/ui";

export function GatePassForm(p: {
  id: string | null;
  initial: GatePassValues;
  /** short: tên viết tắt dùng trong ghi chú "Cấp BĐVĐ xe …" */
  companies: { id: string; name: string; short: string }[];
  suppliers: { id: string; name: string }[];
  materials: { name: string; unit: string }[];
  /** chỉ quản trị mới đổi được công ty */
  canPickCompany: boolean;
}) {
  const router = useRouter();
  const [v, setV] = useState<GatePassValues>(p.initial);
  const [err, setErr] = useState("");
  const [pending, start] = useTransition();
  const set = <K extends keyof GatePassValues>(k: K, val: GatePassValues[K]) => setV((s) => ({ ...s, [k]: val }));
  const setItem = (key: string, patch: Partial<GateItem>) =>
    setV((s) => ({ ...s, items: s.items.map((x) => (x.key === key ? { ...x, ...patch } : x)) }));
  const setVehicle = (key: string, patch: Partial<GateVehicle>) =>
    setV((s) => ({ ...s, vehicles: s.vehicles.map((x) => (x.key === key ? { ...x, ...patch } : x)) }));

  const unitOf = useMemo(() => new Map(p.materials.map((m) => [m.name.trim().toLowerCase(), m.unit])), [p.materials]);
  const shortOf = (id: string) => p.companies.find((c) => c.id === id)?.short ?? "";
  // dòng mới mặc định cấp cho công ty lập giấy, đi trên xe đầu tiên
  const newItem = () => {
    const it = emptyItem(v.companyId);
    const plate = v.vehicles[0]?.plateNo.trim() ?? "";
    return { ...it, plateNo: plate, remark: itemRemark(shortOf(v.companyId), plate) };
  };
  const plates = v.vehicles.map((x) => x.plateNo.trim()).filter(Boolean);
  const hasCrane = v.vehicles.some((x) => x.isCrane);

  function submit(e: React.FormEvent) {
    e.preventDefault();
    setErr("");
    const items = v.items.filter((x) => x.name.trim() || x.qty.trim());
    const vehicles = v.vehicles.filter((x) => x.plateNo.trim() || x.driverName.trim());
    if (!items.length) return setErr("Cần ít nhất một dòng vật tư thiết bị");
    const badCrane = vehicles.find((x) => x.isCrane && (!x.driverName.trim() || !x.driverIdNumber.trim()));
    if (badCrane) return setErr(`Xe cẩu ${badCrane.plateNo || ""} cần có tên và CCCD lái xe`);
    start(async () => {
      const res = await saveGatePass(p.id, { ...v, items, vehicles });
      if (!res.ok) return setErr(res.message);
      router.push(`/thu-tuc/giay-vao-cong/${res.data.id}`);
      router.refresh();
    });
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-4">
      <Card>
        <SectionTitle aside="Giấy phép mang vật tư thiết bị vào dự án">Thông tin chung</SectionTitle>
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-4">
          <Field label="Số giấy" hint="Để trống: tự đánh 0001.MAT.BDCC.LP1PP.yyyymmdd">
            <input className={inputCls} value={v.passNo} onChange={(e) => set("passNo", e.target.value)} />
          </Field>
          <Field label="Công ty lập giấy" hint="Mỗi dòng vật tư chọn công ty nhận riêng">
            <select
              className={inputCls}
              value={v.companyId}
              disabled={!p.canPickCompany}
              onChange={(e) => set("companyId", e.target.value)}
              required
            >
              <option value="">Chọn công ty</option>
              {p.companies.map((c) => (
                <option key={c.id} value={c.id}>
                  {c.name}
                </option>
              ))}
            </select>
          </Field>
          <Field label="Ngày yêu cầu">
            <input type="date" className={inputCls} value={v.requestDate} onChange={(e) => set("requestDate", e.target.value)} required />
          </Field>
          <Field label="Nhà cung cấp giao hàng" hint="Không bắt buộc">
            <select className={inputCls} value={v.supplierId} onChange={(e) => set("supplierId", e.target.value)}>
              <option value="">Không chọn</option>
              {p.suppliers.map((s) => (
                <option key={s.id} value={s.id}>
                  {s.name}
                </option>
              ))}
            </select>
          </Field>
          <Field label="Mang vào từ ngày">
            <input
              type="date"
              className={inputCls}
              value={v.bringInFrom}
              onChange={(e) => {
                const d = e.target.value;
                setV((s) => ({ ...s, bringInFrom: d, bringInTo: s.bringInTo < d ? d : s.bringInTo }));
              }}
              required
            />
          </Field>
          <Field label="Đến ngày">
            <input
              type="date"
              className={inputCls}
              value={v.bringInTo}
              min={v.bringInFrom}
              onChange={(e) => set("bringInTo", e.target.value)}
              required
            />
          </Field>
          <Field label="Giờ vào">
            <input className={inputCls} value={v.bringInTime} placeholder="07h30" onChange={(e) => set("bringInTime", e.target.value)} />
          </Field>
          <Field label="Cổng số">
            <input className={inputCls} value={v.gate} placeholder="A2" onChange={(e) => set("gate", e.target.value)} />
          </Field>
        </div>
      </Card>

      <Card>
        <SectionTitle>1. Thông tin nhà thầu</SectionTitle>
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-4">
          <Field label="Tên nhà thầu">
            <input className={inputCls} value={v.contractorName} onChange={(e) => set("contractorName", e.target.value)} />
          </Field>
          <Field label="Hạng mục / Gói thầu">
            <input className={inputCls} value={v.packageName} onChange={(e) => set("packageName", e.target.value)} />
          </Field>
          <Field label="Phương tiện vận chuyển">
            <input
              className={inputCls}
              value={v.transportMeans}
              placeholder="VD: Xe tải, xe cẩu tự hành"
              onChange={(e) => set("transportMeans", e.target.value)}
            />
          </Field>
          <Field label="Mã nhà thầu trong số giấy" hint="[CTR code], mặc định BDCC">
            <input className={inputCls} value={v.ctrCode} onChange={(e) => set("ctrCode", e.target.value.toUpperCase())} />
          </Field>
          <Field label="Người yêu cầu">
            <input className={inputCls} value={v.requesterName} onChange={(e) => set("requesterName", e.target.value)} />
          </Field>
          <Field label="Chức danh">
            <input className={inputCls} value={v.requesterPosition} onChange={(e) => set("requesterPosition", e.target.value)} />
          </Field>
          <Field label="Số điện thoại">
            <input className={inputCls} inputMode="tel" value={v.requesterPhone} onChange={(e) => set("requesterPhone", e.target.value)} />
          </Field>
        </div>
      </Card>

      <Card>
        <SectionTitle aside="Đánh dấu xe cẩu để lập thêm Visitor request và Safety induction">
          Xe và lái xe ({v.vehicles.length})
        </SectionTitle>
        <div className="flex flex-col gap-3">
          {v.vehicles.map((x, i) => (
            <div key={x.key} className="flex flex-col gap-2 border-b border-[var(--line)] pb-3 last:border-0">
              <div className="grid grid-cols-2 gap-2 sm:grid-cols-[2rem_1.2fr_1.2fr_auto_1.5fr_1.3fr_auto]">
                <span className="num hidden self-center text-sm text-[var(--muted)] sm:block">{i + 1}</span>
                <input
                  className={inputCls}
                  aria-label={`Biển số xe ${i + 1}`}
                  placeholder="Biển số"
                  value={x.plateNo}
                  onChange={(e) => setVehicle(x.key, { plateNo: e.target.value.toUpperCase() })}
                />
                <input
                  className={inputCls}
                  aria-label="Loại xe"
                  placeholder="Loại xe / tải trọng"
                  value={x.vehicleType}
                  onChange={(e) => setVehicle(x.key, { vehicleType: e.target.value })}
                />
                <label className="flex min-h-10 items-center gap-2 text-sm font-medium whitespace-nowrap">
                  <input
                    type="checkbox"
                    className="size-4"
                    checked={x.isCrane}
                    onChange={(e) => setVehicle(x.key, { isCrane: e.target.checked })}
                  />
                  Xe cẩu
                </label>
                <input
                  className={inputCls}
                  aria-label="Lái xe"
                  placeholder={x.isCrane ? "Lái xe *" : "Lái xe"}
                  value={x.driverName}
                  onChange={(e) => setVehicle(x.key, { driverName: e.target.value })}
                />
                <input
                  className={inputCls}
                  aria-label="CCCD lái xe"
                  placeholder={x.isCrane ? "CCCD *" : "CCCD"}
                  inputMode="numeric"
                  value={x.driverIdNumber}
                  onChange={(e) => setVehicle(x.key, { driverIdNumber: e.target.value })}
                />
                <Button
                  type="button"
                  className="px-3"
                  title="Xoá xe"
                  onClick={() => set("vehicles", v.vehicles.filter((y) => y.key !== x.key))}
                >
                  <Icon name="trash" />
                  <span className="sr-only">Xoá xe {i + 1}</span>
                </Button>
              </div>
              {x.isCrane && (
                <div className="grid grid-cols-1 gap-2 rounded-lg bg-[var(--surface-2)] p-2 sm:ml-10 sm:grid-cols-[2fr_1fr_1.5fr]">
                  <input
                    className={inputCls}
                    aria-label="Nơi ở lái xe"
                    placeholder="Nơi ở (theo CCCD)"
                    value={x.driverAddress}
                    onChange={(e) => setVehicle(x.key, { driverAddress: e.target.value })}
                  />
                  <input
                    className={inputCls}
                    aria-label="SĐT lái xe"
                    placeholder="SĐT lái xe"
                    inputMode="tel"
                    value={x.driverPhone}
                    onChange={(e) => setVehicle(x.key, { driverPhone: e.target.value })}
                  />
                  <input
                    className={inputCls}
                    aria-label="Công ty lái xe"
                    placeholder="Công ty (để trống: lấy NCC)"
                    value={x.driverCompany}
                    onChange={(e) => setVehicle(x.key, { driverCompany: e.target.value })}
                  />
                </div>
              )}
            </div>
          ))}
          <div>
            <Button type="button" icon="plus" onClick={() => set("vehicles", [...v.vehicles, emptyVehicle()])}>
              Thêm xe
            </Button>
          </div>
        </div>
      </Card>

      <Card>
        <SectionTitle aside="Mỗi dòng chọn công ty nhận và xe, ghi chú tự điền như mẫu">
          2. Vật tư thiết bị ({v.items.length})
        </SectionTitle>
        <datalist id="gp-materials">
          {p.materials.map((m) => (
            <option key={m.name} value={m.name} />
          ))}
        </datalist>
        <datalist id="gp-plates">
          {plates.map((pl) => (
            <option key={pl} value={pl} />
          ))}
        </datalist>
        <div className="flex flex-col gap-3">
          {v.items.map((x, i) => (
            <div key={x.key} className="flex flex-col gap-2 border-b border-[var(--line)] pb-3 last:border-0">
              <div className="grid grid-cols-2 gap-2 sm:grid-cols-[2rem_2.4fr_0.7fr_0.8fr_1fr_1.2fr_auto]">
                <span className="num hidden self-center text-sm text-[var(--muted)] sm:block">{i + 1}</span>
                <input
                  className={`${inputCls} col-span-2 sm:col-span-1`}
                  aria-label={`Tên vật tư ${i + 1}`}
                  placeholder="Tên vật tư thiết bị"
                  list="gp-materials"
                  value={x.name}
                  onChange={(e) => {
                    const unit = unitOf.get(e.target.value.trim().toLowerCase());
                    setItem(x.key, unit && !x.unit ? { name: e.target.value, unit } : { name: e.target.value });
                  }}
                />
                <input
                  className={inputCls}
                  aria-label="Đơn vị tính"
                  placeholder="ĐVT"
                  value={x.unit}
                  onChange={(e) => setItem(x.key, { unit: e.target.value })}
                />
                <input
                  className={`${inputCls} num text-right`}
                  aria-label="Số lượng"
                  placeholder="SL"
                  inputMode="decimal"
                  value={x.qty}
                  onChange={(e) => setItem(x.key, { qty: e.target.value })}
                />
                <select
                  className={inputCls}
                  aria-label="Cấp cho công ty"
                  title="Công ty nhận hàng"
                  value={x.receiverId}
                  onChange={(e) =>
                    setItem(x.key, { receiverId: e.target.value, remark: itemRemark(shortOf(e.target.value), x.plateNo) })
                  }
                >
                  <option value="">Cấp cho…</option>
                  {p.companies.map((c) => (
                    <option key={c.id} value={c.id}>
                      Cấp {c.short}
                    </option>
                  ))}
                </select>
                <input
                  className={inputCls}
                  aria-label="Xe chở"
                  placeholder="Xe (biển số)"
                  list="gp-plates"
                  value={x.plateNo}
                  onChange={(e) => {
                    const plate = e.target.value.toUpperCase();
                    setItem(x.key, { plateNo: plate, remark: itemRemark(shortOf(x.receiverId), plate) });
                  }}
                />
                <Button
                  type="button"
                  className="px-3"
                  title="Xoá dòng"
                  onClick={() => set("items", v.items.filter((y) => y.key !== x.key))}
                >
                  <Icon name="trash" />
                  <span className="sr-only">Xoá vật tư {i + 1}</span>
                </Button>
              </div>
              <div className="grid grid-cols-2 gap-2 sm:ml-10 sm:grid-cols-[1fr_1fr_2.2fr] sm:pr-12">
                <input
                  className={inputCls}
                  aria-label="Số đăng ký"
                  placeholder="Số đăng ký"
                  value={x.registerNo}
                  onChange={(e) => setItem(x.key, { registerNo: e.target.value })}
                />
                <input
                  className={inputCls}
                  aria-label="Chủng loại"
                  placeholder="Chủng loại"
                  value={x.itemType}
                  onChange={(e) => setItem(x.key, { itemType: e.target.value })}
                />
                <input
                  className={`${inputCls} col-span-2 sm:col-span-1`}
                  aria-label="Ghi chú in ra"
                  placeholder="Ghi chú in ra (tự điền: Cấp BĐVĐ xe …)"
                  value={x.remark}
                  onChange={(e) => setItem(x.key, { remark: e.target.value })}
                />
              </div>
            </div>
          ))}
          <div className="flex flex-wrap gap-2">
            <Button type="button" icon="plus" onClick={() => set("items", [...v.items, newItem()])}>
              Thêm vật tư
            </Button>
            {v.items.length > 0 && (
              <Button
                type="button"
                icon="copy"
                title="Thêm dòng giống dòng cuối, đổi công ty hoặc xe cho nhanh"
                onClick={() => {
                  const last = v.items[v.items.length - 1];
                  set("items", [...v.items, { ...last, key: emptyItem().key, qty: "" }]);
                }}
              >
                Chép dòng cuối
              </Button>
            )}
          </div>
        </div>
      </Card>

      {hasCrane && (
        <Card>
          <SectionTitle aside="Chỉ in khi có xe cẩu">Visitor request (phiếu yêu cầu khách)</SectionTitle>
          <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <Field label="Mục đích vào công trường" className="sm:col-span-2 lg:col-span-4">
              <input className={inputCls} value={v.visitPurpose} onChange={(e) => set("visitPurpose", e.target.value)} />
            </Field>
            <Field label="Người yêu cầu (HSE)">
              <input className={inputCls} value={v.visitorRequesterName} onChange={(e) => set("visitorRequesterName", e.target.value)} />
            </Field>
            <Field label="Vị trí">
              <input
                className={inputCls}
                value={v.visitorRequesterPosition}
                onChange={(e) => set("visitorRequesterPosition", e.target.value)}
              />
            </Field>
            <Field label="Công ty, bộ phận">
              <input
                className={inputCls}
                value={v.visitorRequesterCompany}
                onChange={(e) => set("visitorRequesterCompany", e.target.value)}
              />
            </Field>
            <Field label="Số điện thoại">
              <input
                className={inputCls}
                inputMode="tel"
                value={v.visitorRequesterPhone}
                onChange={(e) => set("visitorRequesterPhone", e.target.value)}
              />
            </Field>
          </div>
        </Card>
      )}

      <Card>
        <Field label="Ghi chú nội bộ (không in)">
          <input className={inputCls} value={v.note} onChange={(e) => set("note", e.target.value)} />
        </Field>
      </Card>

      {err && <Alert>{err}</Alert>}
      <div className="sticky bottom-[var(--tabbar-h)] z-10 -mx-4 flex justify-end gap-2 border-t border-[var(--line)] bg-[var(--surface)]/95 px-4 py-3 backdrop-blur sm:bottom-0">
        <Button type="button" onClick={() => router.back()}>
          Huỷ
        </Button>
        <Button type="submit" variant="primary" icon="check" disabled={pending}>
          {pending ? "Đang lưu…" : "Lưu nháp"}
        </Button>
      </div>
    </form>
  );
}
