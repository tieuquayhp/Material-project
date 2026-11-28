export type Line = {
  materialId: string;
  name: string;
  unit: string;
  qtyRequested: string;
  specText: string;
  purpose: string;
  neededDate: string;
  designQtyT: string;
  barLengthM: string;
  unitWeight: string;
  stockPcs: string;
  stockKg: string;
};

export const emptyLine = (steel: boolean): Line => ({
  materialId: "",
  name: "",
  unit: steel ? "Cây" : "",
  qtyRequested: "",
  specText: "",
  purpose: "",
  neededDate: "",
  designQtyT: "",
  barLengthM: steel ? "11.7" : "",
  unitWeight: "",
  stockPcs: "",
  stockKg: "",
});

const s = (v: unknown) => (v == null ? "" : String(v));

/** Dòng từ DB (request_lines) → state của form */
export function lineFromDb(l: Record<string, unknown>): Line {
  return {
    materialId: s(l.material_id),
    name: s(l.name),
    unit: s(l.unit),
    qtyRequested: s(l.qty_requested),
    specText: s(l.spec_text),
    purpose: s(l.purpose),
    neededDate: s(l.needed_date),
    designQtyT: s(l.design_qty_t),
    barLengthM: s(l.bar_length_m),
    unitWeight: s(l.unit_weight),
    stockPcs: s(l.stock_pcs),
    stockKg: s(l.stock_kg),
  };
}
