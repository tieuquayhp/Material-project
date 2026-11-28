// Nhập phiếu cũ: sinh file SQL (chạy trong Supabase SQL Editor, chạy lại được) + báo cáo đối soát.
// Dùng: pnpm import:legacy   → ghi vào scripts/legacy/out/
import { mkdirSync, readFileSync, readdirSync, writeFileSync, existsSync } from "node:fs";
import path from "node:path";
import { importable, transform, type CompanyCfg, type HangMucMap, type SnapRow, type WebRecord } from "./legacy/transform";

// ---- cấu hình ----
const DIR = path.join(process.cwd(), "scripts", "legacy");
const SNAP_FILE = path.join(DIR, "psnap.json");               // ảnh chụp Lark Base 12/10/2026 (trích từ artifact)
const WEB_DIR = path.join(DIR, "out", "pdn-db", "pdn");       // collection "pdn" của artifact (sửa/xoá/thêm trên web)
const MAP_FILE = path.join(DIR, "hang-muc-map.json");
const OUT_DIR = path.join(DIR, "out");
const SNAP_LABEL = "Lark Base (ảnh chụp 12/10/2026)";
const COMPANIES: CompanyCfg[] = [                              // khớp supabase/seed.sql
  { code: "TV", suffix: "TV", aliases: ["BĐTV"] },
  { code: "VD", suffix: "BĐVĐ", aliases: ["VD", "BĐVD", "VĐ", "BDVD", "VĐBĐ"] },
  { code: "MT", suffix: "BĐMT", aliases: ["MT"] },
];

function readJson<T>(file: string): T {
  if (!existsSync(file)) throw new Error(`Không tìm thấy file ${path.relative(process.cwd(), file)}`);
  return JSON.parse(readFileSync(file, "utf8")) as T;
}

const snap = readJson<SnapRow[]>(SNAP_FILE);
const web: Record<string, WebRecord> = {};
if (existsSync(WEB_DIR)) {
  for (const f of readdirSync(WEB_DIR).filter((f) => f.endsWith(".json") && !f.startsWith("."))) {
    web[f.replace(/\.json$/, "")] = readJson<WebRecord>(path.join(WEB_DIR, f));
  }
}
const map = readJson<HangMucMap>(MAP_FILE);
const rows = transform(snap, web, map, COMPANIES);
const ok = rows.filter(importable);

const q = (v: string | number | null) => (v == null ? "null" : typeof v === "number" ? String(v) : `'${v.replace(/'/g, "''")}'`);
const workItems = Object.entries(map).filter(([k]) => !k.startsWith("_"));

const sql = `-- Nhập ${ok.length} phiếu cũ (${SNAP_LABEL} + phiếu thêm trên web artifact). Sinh bởi scripts/import-legacy.ts.
-- Dán vào Supabase SQL Editor và bấm Run. Chạy lại nhiều lần vẫn an toàn: phiếu được cập nhật theo mã Lark (legacy_id).
begin;

-- 1. hạng mục chuẩn + tên gọi cũ
insert into public.work_items (name, aliases) values
${workItems.map(([n, a]) => `  (${q(n)}, ${q(`{${a.filter(Boolean).map((x) => `"${x.replace(/"/g, '\\"')}"`).join(",")}}`)}::text[])`).join(",\n")}
on conflict (name) do update set aliases = array(select distinct unnest(public.work_items.aliases || excluded.aliases));

-- 2. dữ liệu cũ
create temp table _legacy (legacy_id text, legacy_no text, cty text, seq int, variant text, request_no text, request_date date,
  form_type public.form_type, work_item text, hm_goc text, vat_tu text, expected_date date, delivered_date date,
  status public.request_status, nguon text) on commit drop;
insert into _legacy values
${ok.map((r) => `  (${[r.legacyId, r.legacyNo, r.companyCode, r.seq, r.variant, r.requestNo, r.requestDate, r.formType, r.workItem, r.originalWorkItem, r.materialText, r.expectedDate, r.deliveredDate, r.status, r.source].map(q).join(", ")})`).join(",\n")};

-- 3. bỏ qua phiếu cũ trùng số với phiếu đã lập trong app
drop table if exists _skip;
create temp table _skip as
select l.legacy_id, l.request_no, r.id as app_request_id from _legacy l
join public.companies c on c.code = l.cty
join public.requests r on r.company_id = c.id and r.request_no_seq = l.seq and r.request_no_variant = l.variant
where r.legacy_id is distinct from l.legacy_id;

-- 4. phiếu
insert into public.requests (form_type, company_id, request_no, request_no_seq, request_no_variant, legacy_no, legacy_id,
  request_date, work_item_id, expected_date, delivered_date, note, status)
select l.form_type, c.id, l.request_no, l.seq, l.variant, l.legacy_no, l.legacy_id, l.request_date, w.id, l.expected_date, l.delivered_date,
  concat_ws(' · ', case when l.nguon = 'lark' then 'Nhập từ ${SNAP_LABEL}' else 'Nhập từ web artifact' end,
            case when l.hm_goc <> '' and l.hm_goc <> l.work_item then 'Hạng mục gốc: ' || l.hm_goc end),
  l.status
from _legacy l join public.companies c on c.code = l.cty join public.work_items w on w.name = l.work_item
where l.legacy_id not in (select legacy_id from _skip)
on conflict (legacy_id) do update set
  form_type = excluded.form_type, request_no = excluded.request_no, request_no_seq = excluded.request_no_seq,
  request_no_variant = excluded.request_no_variant, legacy_no = excluded.legacy_no, request_date = excluded.request_date,
  work_item_id = excluded.work_item_id, expected_date = excluded.expected_date, delivered_date = excluded.delivered_date,
  note = excluded.note, status = excluded.status
where public.requests.status in ('approved', 'delivered') and public.requests.workflow_id is null;

-- 5. một dòng vật tư dạng chữ tự do cho mỗi phiếu cũ (thay dòng cũ khi chạy lại)
delete from public.request_lines
where free_text and request_id in (select r.id from public.requests r join _legacy l on l.legacy_id = r.legacy_id);
insert into public.request_lines (request_id, line_no, name, free_text)
select r.id, 1, coalesce(nullif(l.vat_tu, ''), '(không ghi vật tư)'), true
from public.requests r join _legacy l on l.legacy_id = r.legacy_id
where not exists (select 1 from public.request_lines x where x.request_id = r.id);

commit;

-- Kết quả: số phiếu cũ theo công ty, và phiếu bị bỏ qua vì trùng số với phiếu lập trong app
select * from (
  select 1 as thu_tu, 'Phiếu cũ của ' || c.name as muc, count(*)::text as gia_tri
  from public.requests r join public.companies c on c.id = r.company_id where r.legacy_id is not null group by c.name
  union all
  select 2, 'BỎ QUA vì trùng số phiếu lập trong app', string_agg(request_no, ', ') from _skip having count(*) > 0
) k order by thu_tu, muc;
`;

// báo cáo đối soát
const by = (f: (r: (typeof rows)[number]) => string) => rows.reduce<Record<string, number>>((a, r) => ((a[f(r)] = (a[f(r)] ?? 0) + 1), a), {});
const table = (o: Record<string, number>) => Object.entries(o).sort((a, b) => b[1] - a[1]).map(([k, v]) => `| ${k || "(trống)"} | ${v} |`).join("\n");
const md = `# Báo cáo đối soát nhập phiếu cũ

- Nguồn: ${snap.length} phiếu ${SNAP_LABEL}, ${Object.keys(web).length} bản ghi web artifact (${rows.filter((r) => r.source === "web").length} phiếu thêm mới).
- Tổng sau gộp: **${rows.length}** phiếu, nhập được **${ok.length}**, bỏ qua **${rows.length - ok.length}**.

## Theo công ty
| Công ty | Số phiếu |
|---|---|
${table(by((r) => r.companyCode))}

## Theo hạng mục (sau ghép)
| Hạng mục | Số phiếu |
|---|---|
${table(by((r) => r.workItem))}

## Theo trạng thái
| Trạng thái | Số phiếu |
|---|---|
${table(by((r) => (r.status === "delivered" ? "Đã giao đủ" : "Đã duyệt (chưa có ngày giao)")))}

## Phiếu cần xem lại (${rows.filter((r) => r.issues.length).length})
| Số gốc | Công ty | Ghi chú |
|---|---|---|
${rows.filter((r) => r.issues.length).map((r) => `| ${r.legacyNo} | ${r.companyCode} | ${r.issues.join("; ")} |`).join("\n")}

Phiếu cũ trùng số với phiếu đã lập trong app sẽ bị bỏ qua khi chạy SQL; danh sách hiện ở kết quả cuối của SQL Editor.
`;
const csvCell = (v: unknown) => `"${String(v ?? "").replace(/"/g, '""')}"`;
const csv = "\ufeff" + [["Mã Lark", "Số gốc", "Số chuẩn", "Công ty", "Ngày", "Loại", "Hạng mục", "Hạng mục gốc", "Vật tư", "Ngày dự kiến", "Ngày giao", "Trạng thái", "Nguồn", "Ghi chú"].map(csvCell).join(",")]
  .concat(rows.map((r) => [r.legacyId, r.legacyNo, r.requestNo, r.companyCode, r.requestDate, r.formType === "steel" ? "Thép" : "Khác", r.workItem, r.originalWorkItem, r.materialText, r.expectedDate, r.deliveredDate, r.status, r.source, r.issues.join("; ")].map(csvCell).join(",")))
  .join("\r\n");

mkdirSync(OUT_DIR, { recursive: true });
writeFileSync(path.join(OUT_DIR, "import-legacy.sql"), sql);
writeFileSync(path.join(OUT_DIR, "doi-soat.md"), md);
writeFileSync(path.join(OUT_DIR, "doi-soat.csv"), csv);
console.log(`Đã ghi ${ok.length}/${rows.length} phiếu vào scripts/legacy/out/import-legacy.sql (+ doi-soat.md, doi-soat.csv)`);
