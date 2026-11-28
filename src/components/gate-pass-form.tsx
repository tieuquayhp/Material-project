"use client";
import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { saveGatePass } from "@/lib/actions/gate-passes";
import { vi } from "@/lib/i18n/vi";
import {
  emptyPerson,
  emptyVehicle,
  type GatePassValues,
  type GatePerson,
  type GateVehicle,
} from "@/lib/gate-pass-types";
import { Icon } from "@/components/icons";
import { Alert, Button, Card, Field, SectionTitle, inputCls } from "@/components/ui";

export function GatePassForm(p: {
  id: string | null;
  initial: GatePassValues;
  companies: { id: string; name: string }[];
  suppliers: { id: string; name: string }[];
  /** chỉ quản trị/đơn vị xem mọi công ty mới đổi được công ty */
  canPickCompany: boolean;
}) {
  const router = useRouter();
  const [v, setV] = useState<GatePassValues>(p.initial);
  const [err, setErr] = useState("");
  const [pending, start] = useTransition();
  const set = <K extends keyof GatePassValues>(k: K, val: GatePassValues[K]) => setV((s) => ({ ...s, [k]: val }));

  const setPerson = (key: string, patch: Partial<GatePerson>) =>
    set("people", v.people.map((x) => (x.key === key ? { ...x, ...patch } : x)));
  const setVehicle = (key: string, patch: Partial<GateVehicle>) =>
    set("vehicles", v.vehicles.map((x) => (x.key === key ? { ...x, ...patch } : x)));

  // dán danh sách từ Excel: mỗi dòng "Họ tên<TAB>CCCD<TAB>Năm sinh<TAB>SĐT<TAB>Chức danh"
  const pastePeople = (text: string) => {
    const rows = text
      .split(/\r?\n/)
      .map((r) => r.split("\t").map((c) => c.trim()))
      .filter((r) => r[0]);
    if (rows.length < 2 && !text.includes("\t")) return false;
    set("people", [
      ...v.people.filter((x) => x.fullName.trim()),
      ...rows.map(([fullName = "", idNumber = "", birthYear = "", phone = "", job = ""]) => ({
        ...emptyPerson(),
        fullName,
        idNumber,
        birthYear,
        phone,
        job,
      })),
    ]);
    return true;
  };

  function submit(e: React.FormEvent) {
    e.preventDefault();
    setErr("");
    const people = v.people.filter((x) => x.fullName.trim() || x.idNumber.trim());
    const vehicles = v.vehicles.filter((x) => x.plateNo.trim() || x.driverName.trim());
    if (!people.length && !vehicles.length) return setErr(vi.errors.GP_EMPTY);
    start(async () => {
      const res = await saveGatePass(p.id, { ...v, people, vehicles });
      if (!res.ok) return setErr(res.message);
      router.push(`/thu-tuc/giay-vao-cong/${res.data.id}`);
      router.refresh();
    });
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-4">
      <Card>
        <SectionTitle>Thông tin chung</SectionTitle>
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-4">
          <Field label="Số giấy" hint="Để trống để tự đánh số GVC-0001">
            <input className={inputCls} value={v.passNo} onChange={(e) => set("passNo", e.target.value)} />
          </Field>
          <Field label="Công ty">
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
          <Field label="Mục đích vào cổng">
            <select
              className={inputCls}
              value={v.purpose}
              onChange={(e) => set("purpose", e.target.value as GatePassValues["purpose"])}
            >
              {Object.entries(vi.gatePassPurpose).map(([k, label]) => (
                <option key={k} value={k}>
                  {label}
                </option>
              ))}
            </select>
          </Field>
          <Field label="Nhà cung cấp / đơn vị đi cùng" hint="Không bắt buộc">
            <select className={inputCls} value={v.supplierId} onChange={(e) => set("supplierId", e.target.value)}>
              <option value="">Không chọn</option>
              {p.suppliers.map((s) => (
                <option key={s.id} value={s.id}>
                  {s.name}
                </option>
              ))}
            </select>
          </Field>
          <Field label="Từ ngày">
            <input
              type="date"
              className={inputCls}
              value={v.validFrom}
              onChange={(e) => {
                const d = e.target.value;
                setV((s) => ({ ...s, validFrom: d, validTo: s.validTo < d ? d : s.validTo }));
              }}
              required
            />
          </Field>
          <Field label="Đến ngày">
            <input
              type="date"
              className={inputCls}
              value={v.validTo}
              min={v.validFrom}
              onChange={(e) => set("validTo", e.target.value)}
              required
            />
          </Field>
          <Field label="Cổng vào">
            <input
              className={inputCls}
              value={v.gate}
              placeholder="VD: Cổng số 1"
              onChange={(e) => set("gate", e.target.value)}
            />
          </Field>
          <Field label="Khu vực làm việc">
            <input
              className={inputCls}
              value={v.workArea}
              placeholder="VD: Bãi tập kết thép"
              onChange={(e) => set("workArea", e.target.value)}
            />
          </Field>
          <Field label="Nội dung công việc / hàng hoá" className="sm:col-span-2 lg:col-span-4">
            <textarea
              rows={2}
              className={inputCls}
              value={v.content}
              placeholder="VD: Giao thép D16, D20 theo đơn ĐH-0012"
              onChange={(e) => set("content", e.target.value)}
            />
          </Field>
          <Field label="Người phụ trách liên hệ">
            <input className={inputCls} value={v.contactName} onChange={(e) => set("contactName", e.target.value)} />
          </Field>
          <Field label="SĐT liên hệ">
            <input
              className={inputCls}
              inputMode="tel"
              value={v.contactPhone}
              onChange={(e) => set("contactPhone", e.target.value)}
            />
          </Field>
          <Field label="Ghi chú" className="sm:col-span-2">
            <input className={inputCls} value={v.note} onChange={(e) => set("note", e.target.value)} />
          </Field>
        </div>
      </Card>

      <Card>
        <SectionTitle aside="Có thể dán cả bảng từ Excel vào ô Họ tên">Danh sách người ({v.people.length})</SectionTitle>
        <div className="flex flex-col gap-3">
          {v.people.map((x, i) => (
            <div
              key={x.key}
              className="grid grid-cols-2 gap-2 border-b border-[var(--line)] pb-3 last:border-0 sm:grid-cols-[2rem_2fr_1.3fr_0.8fr_1.2fr_1.2fr_auto]"
            >
              <span className="num hidden self-center text-sm text-[var(--muted)] sm:block">{i + 1}</span>
              <input
                className={`${inputCls} col-span-2 sm:col-span-1`}
                aria-label={`Họ tên người ${i + 1}`}
                placeholder="Họ và tên"
                value={x.fullName}
                onChange={(e) => setPerson(x.key, { fullName: e.target.value })}
                onPaste={(e) => {
                  if (pastePeople(e.clipboardData.getData("text"))) e.preventDefault();
                }}
              />
              <input
                className={inputCls}
                aria-label="Số CCCD"
                placeholder="Số CCCD"
                inputMode="numeric"
                value={x.idNumber}
                onChange={(e) => setPerson(x.key, { idNumber: e.target.value })}
              />
              <input
                className={inputCls}
                aria-label="Năm sinh"
                placeholder="Năm sinh"
                inputMode="numeric"
                maxLength={4}
                value={x.birthYear}
                onChange={(e) => setPerson(x.key, { birthYear: e.target.value })}
              />
              <input
                className={inputCls}
                aria-label="Số điện thoại"
                placeholder="SĐT"
                inputMode="tel"
                value={x.phone}
                onChange={(e) => setPerson(x.key, { phone: e.target.value })}
              />
              <input
                className={inputCls}
                aria-label="Chức danh"
                placeholder="Chức danh / nghề"
                value={x.job}
                onChange={(e) => setPerson(x.key, { job: e.target.value })}
              />
              <Button
                type="button"
                variant="ghost"
                className="px-3"
                title="Xoá dòng"
                onClick={() => set("people", v.people.filter((y) => y.key !== x.key))}
              >
                <Icon name="trash" />
                <span className="sr-only">Xoá người {i + 1}</span>
              </Button>
            </div>
          ))}
          <div>
            <Button type="button" icon="plus" onClick={() => set("people", [...v.people, emptyPerson()])}>
              Thêm người
            </Button>
          </div>
        </div>
      </Card>

      <Card>
        <SectionTitle>Danh sách xe ({v.vehicles.length})</SectionTitle>
        <div className="flex flex-col gap-3">
          {v.vehicles.map((x, i) => (
            <div
              key={x.key}
              className="grid grid-cols-2 gap-2 border-b border-[var(--line)] pb-3 last:border-0 sm:grid-cols-[2rem_1.2fr_1.3fr_1.5fr_2fr_auto]"
            >
              <span className="num hidden self-center text-sm text-[var(--muted)] sm:block">{i + 1}</span>
              <input
                className={inputCls}
                aria-label={`Biển số xe ${i + 1}`}
                placeholder="Biển số"
                value={x.plateNo}
                onChange={(e) => setVehicle(x.key, { plateNo: e.target.value })}
              />
              <input
                className={inputCls}
                aria-label="Loại xe"
                placeholder="Loại xe / tải trọng"
                value={x.vehicleType}
                onChange={(e) => setVehicle(x.key, { vehicleType: e.target.value })}
              />
              <input
                className={inputCls}
                aria-label="Lái xe"
                placeholder="Lái xe"
                value={x.driverName}
                onChange={(e) => setVehicle(x.key, { driverName: e.target.value })}
              />
              <input
                className={inputCls}
                aria-label="Hàng chở theo"
                placeholder="Hàng chở theo"
                value={x.cargo}
                onChange={(e) => setVehicle(x.key, { cargo: e.target.value })}
              />
              <Button
                type="button"
                variant="ghost"
                className="px-3"
                title="Xoá dòng"
                onClick={() => set("vehicles", v.vehicles.filter((y) => y.key !== x.key))}
              >
                <Icon name="trash" />
                <span className="sr-only">Xoá xe {i + 1}</span>
              </Button>
            </div>
          ))}
          <div>
            <Button type="button" icon="plus" onClick={() => set("vehicles", [...v.vehicles, emptyVehicle()])}>
              Thêm xe
            </Button>
          </div>
        </div>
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
