import "server-only";
import { supabaseServer } from "@/lib/supabase/server";

/** Dashboard khối lượng (spec 002 / US3): bộ lọc chung cho trang và file Excel */
export type VolumeFlag = "over" | "outside_contract" | "unlimited" | "ok";
export const FLAG_LABEL: Record<VolumeFlag, string> = {
  over: "Vượt hợp đồng",
  outside_contract: "Ngoài hợp đồng",
  unlimited: "Không giới hạn",
  ok: "Trong hợp đồng",
};

export interface VolumeRow {
  company_id: string;
  company_code: string;
  supplier_id: string | null;
  ma_ncc: string | null;
  supplier_name: string | null;
  material_id: string | null;
  name_key: string | null;
  item_name: string | null;
  unit: string;
  qty_supplied_cum: number;
  amount_cum: number;
  last_round: number | null;
  last_doc_date: string | null;
  qty_in_period: number | null;
  qty_ordered: number;
  qty_contract: number | null;
  qty_remaining: number | null;
  flag: VolumeFlag;
  /** KL hợp đồng với chủ đầu tư của vật tư (danh mục Vật tư); null = chưa nhập */
  qty_owner: number | null;
}

export interface VolumeFilter {
  /** Có thể chọn nhiều nhà cung cấp (?ncc=a&ncc=b); rỗng = tất cả */
  ncc: string[];
  cty: string;
  vt: string;
  hd: string;
  tu: string;
  den: string;
  co: string;
  q: string;
  /** Nhóm theo: nhà cung cấp, vật tư; rỗng = không nhóm */
  gr: "" | "ncc" | "vt";
}

const isUuid = (s: string) => /^[0-9a-f-]{36}$/i.test(s);
const isDate = (s: string) => /^\d{4}-\d{2}-\d{2}$/.test(s);

export function parseVolumeFilter(sp: Record<string, string | string[] | undefined>): VolumeFilter {
  const g = (k: string) => {
    const v = sp[k];
    return (Array.isArray(v) ? v[0] : v ?? "").trim();
  };
  return {
    ncc: [...new Set((Array.isArray(sp.ncc) ? sp.ncc : [sp.ncc ?? ""]).map((x) => x.trim()).filter(isUuid))].slice(0, 200),
    cty: isUuid(g("cty")) ? g("cty") : "",
    vt: isUuid(g("vt")) ? g("vt") : "",
    hd: isUuid(g("hd")) ? g("hd") : "",
    tu: isDate(g("tu")) ? g("tu") : "",
    den: isDate(g("den")) ? g("den") : "",
    co: ["over", "outside_contract", "unlimited", "ok"].includes(g("co")) ? g("co") : "",
    q: g("q").slice(0, 100),
    gr: g("gr") === "ncc" || g("gr") === "vt" ? (g("gr") as "ncc" | "vt") : "",
  };
}

const fold = (s: string) => s.normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/[đĐ]/g, "d").toLowerCase();

/** Gọi volume_summary theo bộ lọc; cờ và từ khoá lọc thêm phía server */
export async function loadVolume(f: VolumeFilter) {
  const sb = await supabaseServer();
  const { data, error } = await sb.rpc("volume_summary", {
    p_from: f.tu || null,
    p_to: f.den || null,
    p_supplier: f.ncc.length === 1 ? f.ncc[0] : null, // nhiều NCC: lấy tất cả rồi lọc bên dưới
    p_company: f.cty || null,
    p_material: f.vt || null,
    p_contract: f.hd || null,
  });
  const multi = new Set(f.ncc);
  // KL hợp đồng với CĐT theo vật tư (chỉ các vật tư đã nhập)
  const { data: owner } = await sb.from("materials").select("id, qty_owner_contract").not("qty_owner_contract", "is", null).limit(10000);
  const ownerQty = new Map((owner ?? []).map((m) => [m.id as string, Number(m.qty_owner_contract)]));
  const all = ((data ?? []) as Omit<VolumeRow, "qty_owner">[])
    .filter((r) => f.ncc.length < 2 || (r.supplier_id != null && multi.has(r.supplier_id)))
    .map((r) => ({
    ...r,
    qty_supplied_cum: Number(r.qty_supplied_cum),
    amount_cum: Number(r.amount_cum),
    qty_ordered: Number(r.qty_ordered),
    qty_in_period: r.qty_in_period == null ? null : Number(r.qty_in_period),
    qty_contract: r.qty_contract == null ? null : Number(r.qty_contract),
    qty_remaining: r.qty_remaining == null ? null : Number(r.qty_remaining),
    qty_owner: r.material_id ? (ownerQty.get(r.material_id) ?? null) : null,
  }));
  const fq = fold(f.q);
  const rows = all.filter(
    (r) => (!f.co || r.flag === f.co) && (!fq || fold(`${r.supplier_name ?? ""} ${r.ma_ncc ?? ""} ${r.item_name ?? ""}`).includes(fq)),
  );
  return { all, rows, error };
}

export const volumeQuery = (f: VolumeFilter) => {
  const u = new URLSearchParams();
  for (const [k, v] of Object.entries(f)) {
    if (Array.isArray(v)) v.forEach((x) => u.append(k, x));
    else if (v) u.set(k, v);
  }
  return u.toString();
};

/** Khoá nhóm vật tư (cùng vật tư danh mục, hoặc cùng tên khi chưa ghép danh mục) */
export const materialKey = (r: Pick<VolumeRow, "material_id" | "name_key" | "item_name">) => r.material_id ?? r.name_key ?? r.item_name ?? "";

/** Tổng lũy kế đã cấp của từng vật tư trong tập dòng đang xem (mọi NCC, mọi công ty) */
export function suppliedByMaterial(rows: VolumeRow[]) {
  const m = new Map<string, number>();
  for (const r of rows) m.set(materialKey(r), (m.get(materialKey(r)) ?? 0) + r.qty_supplied_cum);
  return m;
}

/** Tỉ lệ đã cấp so với hợp đồng CĐT (0..), null nếu chưa có số CĐT */
export const ownerRatio = (supplied: number, owner: number | null) => (owner && owner > 0 ? supplied / owner : null);
