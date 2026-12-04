import { Check } from "@/components/admin-form";
import { Field, inputCls } from "@/components/ui";

export type MaterialRow = {
  id: string;
  code: string | null;
  name: string;
  unit: string;
  group: string | null;
  is_steel: boolean;
  steel_length_m: number | null;
  steel_unit_weight: number | null;
  qty_owner_contract?: number | null;
  is_active: boolean;
  aliases: string[];
  note: string | null;
};

export function MaterialFields({ m }: { m?: MaterialRow }) {
  return (
    <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
      {m && <input type="hidden" name="id" value={m.id} />}
      <Field label="Tên vật tư" className="col-span-2">
        <input name="name" defaultValue={m?.name} required className={inputCls} />
      </Field>
      <Field label="Đơn vị tính">
        <input name="unit" defaultValue={m?.unit} required className={inputCls} />
      </Field>
      <Field label="Mã">
        <input name="code" defaultValue={m?.code ?? ""} className={inputCls} />
      </Field>
      <Field label="Nhóm" hint="VLXD, VLPT, CCDC…">
        <input name="group" defaultValue={m?.group ?? ""} className={inputCls} />
      </Field>
      <Field label="Dài cây thép (m)">
        <input
          name="steel_length_m"
          inputMode="decimal"
          defaultValue={m?.steel_length_m ?? ""}
          className={inputCls}
        />
      </Field>
      <Field label="Đơn trọng (kg/m)">
        <input
          name="steel_unit_weight"
          inputMode="decimal"
          defaultValue={m?.steel_unit_weight ?? ""}
          className={inputCls}
        />
      </Field>
      <Field label="KL hợp đồng với CĐT" hint="Theo đơn vị tính, cả dự án; dùng tính tỉ lệ ở trang Khối lượng">
        <input
          name="qty_owner_contract"
          inputMode="decimal"
          defaultValue={m?.qty_owner_contract ?? ""}
          className={inputCls}
        />
      </Field>
      <div className="flex flex-wrap items-end gap-x-4">
        <Check name="is_steel" label="Là thép" defaultChecked={m?.is_steel} />
        <Check name="is_active" label="Đang dùng" defaultChecked={m?.is_active ?? true} />
      </div>
      <Field
        label="Tên gọi khác"
        hint="Cách nhau bằng dấu chấm phẩy, dùng khi tìm kiếm và ghép tên từ phiếu"
        className="col-span-2 sm:col-span-4"
      >
        <input name="aliases" defaultValue={m?.aliases.join("; ") ?? ""} className={inputCls} />
      </Field>
      <Field label="Ghi chú" className="col-span-2 sm:col-span-4">
        <input name="note" defaultValue={m?.note ?? ""} className={inputCls} />
      </Field>
    </div>
  );
}

export type SupplierRow = {
  id: string;
  code: string | null;
  name: string;
  tax_code: string | null;
  is_active: boolean;
  address: string;
  phone: string;
  email: string;
  contact_name: string;
  contract_no: string;
  bank_account: string;
  note: string;
};
export const SUPPLIER_SELECT =
  "id, code, name, tax_code, is_active, address, phone, email, contact_name, contract_no, bank_account, note";

export function SupplierFields({ s }: { s?: SupplierRow }) {
  const t = (k: keyof SupplierRow) => (s?.[k] as string | null) ?? "";
  return (
    <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
      {s && <input type="hidden" name="id" value={s.id} />}
      <Field label="Tên nhà cung cấp" className="col-span-2 sm:col-span-3">
        <input name="name" defaultValue={t("name")} required className={inputCls} />
      </Field>
      <Field label="Mã" hint="vd: SIKA">
        <input name="code" defaultValue={t("code")} className={inputCls} />
      </Field>
      <Field label="Mã số thuế">
        <input name="tax_code" defaultValue={t("tax_code")} className={`${inputCls} num`} />
      </Field>
      <Field label="Số hợp đồng nguyên tắc" hint="Tự điền khi in đơn" className="sm:col-span-2">
        <input
          name="contract_no"
          defaultValue={t("contract_no")}
          placeholder="vd: 1304/2026/HĐNT/PV-BD"
          className={inputCls}
        />
      </Field>
      <Field label="Người liên hệ">
        <input name="contact_name" defaultValue={t("contact_name")} className={inputCls} />
      </Field>
      <Field label="Điện thoại">
        <input name="phone" type="tel" defaultValue={t("phone")} className={`${inputCls} num`} />
      </Field>
      <Field label="Email">
        <input name="email" type="email" defaultValue={t("email")} className={inputCls} />
      </Field>
      <Field label="Tài khoản ngân hàng" className="col-span-2">
        <input name="bank_account" defaultValue={t("bank_account")} className={inputCls} />
      </Field>
      <Field label="Địa chỉ" className="col-span-2 sm:col-span-3">
        <input name="address" defaultValue={t("address")} className={inputCls} />
      </Field>
      <div className="flex items-end">
        <Check name="is_active" label="Đang dùng" defaultChecked={s?.is_active ?? true} />
      </div>
      <Field label="Ghi chú" className="col-span-2 sm:col-span-4">
        <input name="note" defaultValue={t("note")} className={inputCls} />
      </Field>
    </div>
  );
}
