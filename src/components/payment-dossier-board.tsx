"use client";
import { useEffect, useMemo, useRef, useState, useTransition, type ReactNode } from "react";
import { useRouter } from "next/navigation";
import { supabaseBrowser } from "@/lib/supabase/client";
import { formatSize, storagePath } from "@/lib/attachments";
import {
  FILE_KINDS,
  PAYMENT_BUCKET,
  PAYMENT_MAX_MB,
  dossierStats,
  dotLabel,
  filesOf,
  filterDossiers,
  fold,
  isPdf,
  type DossierFile,
  type DossierFilter,
  type DossierRow,
  type FileKind,
  type SupplierOption,
} from "@/lib/payment-dossiers";
import { addDossierFiles, deleteDossier, removeDossierFile, saveDossier } from "@/lib/actions/payment-dossiers";
import { Icon } from "@/components/icons";
import { Alert, Button, Card, EmptyState, cx, inputCls } from "@/components/ui";

type Msg = { tone: "error" | "ok" | "warn"; text: string } | null;
type Dialog = { row: DossierRow | null } | null;

const FILTERS: { key: DossierFilter; label: string }[] = [
  { key: "all", label: "Tất cả" },
  { key: "no-payment", label: "Chưa có Hồ sơ thanh toán" },
  { key: "no-debt", label: "Chưa có Hồ sơ báo nợ" },
];

/** Tải PDF thẳng từ trình duyệt lên kho payment-files, rồi ghi dòng file bằng server action. Trả về thông báo lỗi (nếu có). */
async function uploadPdfs(
  dossierId: string,
  kind: FileKind,
  files: File[],
  onProgress: (text: string) => void,
): Promise<{ done: number; error?: string }> {
  const pdfs = files.filter(isPdf);
  const skipped = files.length - pdfs.length;
  if (!pdfs.length) return { done: 0, error: "Chỉ nhận file PDF" };
  const tooBig = pdfs.find((f) => f.size > PAYMENT_MAX_MB * 1024 * 1024);
  if (tooBig) return { done: 0, error: `File “${tooBig.name}” lớn hơn ${PAYMENT_MAX_MB} MB, chưa tải lên.` };
  const sb = supabaseBrowser();
  const uploaded: { path: string; name: string; mime: string; size: number }[] = [];
  for (const [i, f] of pdfs.entries()) {
    onProgress(`Đang tải ${i + 1}/${pdfs.length}: ${f.name}`);
    const path = storagePath(dossierId, f.name);
    const up = await sb.storage
      .from(PAYMENT_BUCKET)
      .upload(path, new Blob([f], { type: "application/pdf" }), { contentType: "application/pdf", upsert: false });
    if (up.error) {
      if (uploaded.length) await addDossierFiles(dossierId, kind, uploaded);
      return { done: uploaded.length, error: `Không tải được “${f.name}”: ${up.error.message}` };
    }
    uploaded.push({ path, name: f.name, mime: "application/pdf", size: f.size });
  }
  const r = await addDossierFiles(dossierId, kind, uploaded);
  if (!r.ok) return { done: 0, error: r.message };
  return { done: uploaded.length, error: skipped ? `Đã bỏ qua ${skipped} file không phải PDF` : undefined };
}

function Modal({ title, onClose, children, wide }: { title: string; onClose: () => void; children: ReactNode; wide?: boolean }) {
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && onClose();
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [onClose]);
  return (
    <div role="dialog" aria-modal="true" aria-label={title} className="fixed inset-0 z-50 flex items-start justify-center overflow-y-auto bg-black/60 p-3 sm:p-6" onClick={onClose}>
      <div
        className={cx("flex w-full flex-col overflow-hidden rounded-xl bg-[var(--surface)] shadow-xl", wide ? "h-[calc(100dvh-1.5rem)] max-w-5xl sm:h-[calc(100dvh-3rem)]" : "max-w-lg")}
        onClick={(e) => e.stopPropagation()}
      >
        <div className="flex items-center gap-2 border-b border-[var(--line)] px-4 py-2.5">
          <h2 className="min-w-0 flex-1 truncate text-base font-semibold">{title}</h2>
          <Button type="button" icon="x" className="px-2.5" aria-label="Đóng" onClick={onClose} />
        </div>
        {children}
      </div>
    </div>
  );
}

function IconBtn({ icon, label, onClick, danger }: { icon: "download" | "trash" | "pencil"; label: string; onClick: () => void; danger?: boolean }) {
  return (
    <button type="button" onClick={onClick} title={label} aria-label={label} className={cx("inline-flex size-8 shrink-0 items-center justify-center rounded text-[var(--muted)] hover:bg-[var(--surface-2)]", danger ? "hover:text-[var(--danger)]" : "hover:text-[var(--fg)]")}>
      <Icon name={icon} className="size-4" />
    </button>
  );
}

export function PaymentDossierBoard({ rows, suppliers, canWrite }: { rows: DossierRow[]; suppliers: SupplierOption[]; canWrite: boolean }) {
  const router = useRouter();
  const [, startTransition] = useTransition();
  const [filter, setFilter] = useState<DossierFilter>("all");
  const [query, setQuery] = useState("");
  const [supplierId, setSupplierId] = useState("");
  const [dialog, setDialog] = useState<Dialog>(null);
  const [preview, setPreview] = useState<{ name: string; url: string } | null>(null);
  const [confirm, setConfirm] = useState<string | null>(null);
  const [busy, setBusy] = useState("");
  const [msg, setMsg] = useState<Msg>(null);

  const stats = useMemo(() => dossierStats(rows), [rows]);
  const shown = useMemo(() => filterDossiers(rows, filter, query, supplierId), [rows, filter, query, supplierId]);
  const usedSuppliers = useMemo(
    () => Array.from(new Map(rows.map((r) => [r.supplierId, r.supplierName])).entries()).sort((a, b) => a[1].localeCompare(b[1], "vi")),
    [rows],
  );
  const refresh = () => startTransition(() => router.refresh());

  useEffect(() => {
    if (!preview) return;
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && setPreview(null);
    window.addEventListener("keydown", onKey);
    return () => {
      window.removeEventListener("keydown", onKey);
      URL.revokeObjectURL(preview.url);
    };
  }, [preview]);

  async function signedUrl(f: DossierFile, download = false) {
    const { data, error } = await supabaseBrowser()
      .storage.from(PAYMENT_BUCKET)
      .createSignedUrl(f.storage_path, 600, download ? { download: f.file_name } : undefined);
    if (error || !data) {
      setMsg({ tone: "error", text: "Không mở được file, hãy thử lại" });
      return null;
    }
    return data.signedUrl;
  }
  async function view(f: DossierFile) {
    const url = await signedUrl(f);
    if (!url) return;
    setBusy(`Đang mở ${f.file_name}`);
    try {
      const res = await fetch(url);
      if (!res.ok) throw new Error(String(res.status));
      // gắn đúng kiểu PDF để trình duyệt xem ngay trong trang thay vì bắt tải về
      const blob = new Blob([await res.blob()], { type: "application/pdf" });
      setPreview({ name: f.file_name, url: URL.createObjectURL(blob) });
    } catch {
      setMsg({ tone: "error", text: "Không mở được file, hãy thử lại" });
    } finally {
      setBusy("");
    }
  }
  async function download(f: DossierFile) {
    const url = await signedUrl(f, true);
    if (url) window.location.href = url;
  }
  async function upload(row: DossierRow, kind: FileKind, input: HTMLInputElement) {
    const files = Array.from(input.files ?? []);
    if (!files.length) return;
    setMsg(null);
    const key = `${row.id}:${kind}`;
    setBusy(key);
    const r = await uploadPdfs(row.id, kind, files, (text) => setMsg({ tone: "warn", text }));
    setBusy("");
    input.value = "";
    if (r.done) {
      setMsg({ tone: r.error ? "warn" : "ok", text: `Đã tải ${r.done} file vào ${FILE_KINDS.find((k) => k.key === kind)!.label}${r.error ? ` · ${r.error}` : ""}` });
      refresh();
    } else setMsg({ tone: "error", text: r.error ?? "Không tải được file" });
  }
  async function removeFile(f: DossierFile) {
    setConfirm(null);
    const r = await removeDossierFile(f.id);
    if (!r.ok) return setMsg({ tone: "error", text: r.message });
    setMsg({ tone: "ok", text: `Đã xoá “${f.file_name}”` });
    refresh();
  }
  async function removeDossier(row: DossierRow) {
    setConfirm(null);
    const r = await deleteDossier(row.id);
    if (!r.ok) return setMsg({ tone: "error", text: r.message });
    setMsg({ tone: "ok", text: `Đã xoá hồ sơ ${row.supplierName} · ${dotLabel(row.dot)}` });
    refresh();
  }

  const kpis: [string, number][] = [
    ["Số hồ sơ", stats.dossiers],
    ["Nhà cung cấp", stats.suppliers],
    ["File Hồ sơ thanh toán", stats.payment],
    ["File Hồ sơ báo nợ", stats.debt],
  ];

  return (
    <div className="flex flex-col gap-4">
      <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
        {kpis.map(([label, n]) => (
          <Card key={label}>
            <p className="text-xs font-medium text-[var(--muted)]">{label}</p>
            <p className="num mt-1 text-2xl font-bold">{n}</p>
          </Card>
        ))}
      </div>

      <div role="group" aria-label="Lọc hồ sơ" className="flex flex-wrap gap-2">
        {FILTERS.map((f) => (
          <button
            key={f.key}
            type="button"
            aria-pressed={filter === f.key}
            onClick={() => setFilter(f.key)}
            className={cx(
              "min-h-9 rounded-full border px-3.5 text-sm font-semibold transition-colors",
              filter === f.key ? "border-[var(--accent)] bg-[var(--accent)] text-[var(--on-accent)]" : "border-[var(--line)] bg-[var(--surface)] hover:bg-[var(--surface-2)]",
            )}
          >
            {f.label}
          </button>
        ))}
      </div>

      <div className="flex flex-wrap items-center gap-2">
        <div className="relative min-w-56 flex-1">
          <Icon name="search" className="pointer-events-none absolute top-1/2 left-3 size-4 -translate-y-1/2 text-[var(--muted)]" />
          <input type="search" value={query} onChange={(e) => setQuery(e.target.value)} placeholder="Tìm nhà cung cấp, đợt, tên file… (gõ không dấu cũng được)" aria-label="Tìm hồ sơ thanh toán" className={`${inputCls} pl-9`} />
        </div>
        <select value={supplierId} onChange={(e) => setSupplierId(e.target.value)} aria-label="Lọc theo nhà cung cấp" className={`${inputCls} sm:w-64`}>
          <option value="">Tất cả nhà cung cấp</option>
          {usedSuppliers.map(([id, name]) => (
            <option key={id} value={id}>
              {name}
            </option>
          ))}
        </select>
        {canWrite && (
          <Button type="button" variant="primary" icon="plus" onClick={() => setDialog({ row: null })}>
            Thêm hồ sơ
          </Button>
        )}
      </div>

      {msg && <Alert tone={msg.tone}>{msg.text}</Alert>}
      <p className="num text-sm text-[var(--muted)]">
        {shown.length} / {rows.length} hồ sơ
      </p>

      {shown.length === 0 ? (
        <EmptyState>{rows.length ? "Không có hồ sơ nào khớp bộ lọc." : canWrite ? "Chưa có hồ sơ thanh toán. Bấm “Thêm hồ sơ” để tạo hồ sơ đầu tiên." : "Chưa có hồ sơ thanh toán."}</EmptyState>
      ) : (
        <div className="overflow-hidden rounded-xl border border-[var(--line)] bg-[var(--surface)]">
          <div className="hidden grid-cols-[minmax(0,1.3fr)_minmax(0,1fr)_minmax(0,1fr)_auto] gap-3 border-b border-[var(--line)] bg-[var(--surface-2)] px-3 py-2 text-xs font-semibold text-[var(--muted)] md:grid">
            <span>Nhà cung cấp · Đợt</span>
            {FILE_KINDS.map((k) => (
              <span key={k.key}>{k.label}</span>
            ))}
            {canWrite ? <span className="w-[4.75rem]" /> : <span />}
          </div>
          <ul className="divide-y divide-[var(--line)]">
            {shown.map((r) => (
              <li key={r.id} className="grid items-start gap-x-3 gap-y-1.5 px-3 py-2 md:grid-cols-[minmax(0,1.3fr)_minmax(0,1fr)_minmax(0,1fr)_auto]">
                <p className="min-w-0 text-sm font-semibold break-words">
                  {r.supplierName}
                  <span className="ml-2 rounded-full bg-[var(--accent-soft)] px-2 py-0.5 text-xs font-semibold whitespace-nowrap text-[var(--accent)]">{dotLabel(r.dot)}</span>
                </p>
                {FILE_KINDS.map((k) => {
                  const list = filesOf(r, k.key);
                  const key = `${r.id}:${k.key}`;
                  return (
                    <div key={k.key} className="flex min-w-0 flex-col gap-0.5">
                      <span className="text-[11px] font-semibold text-[var(--muted)] md:hidden">{k.label}</span>
                      {list.length === 0 && !canWrite && <span className="text-xs text-[var(--muted)]">—</span>}
                      {list.map((f) => (
                        <div key={f.id} className="flex min-w-0 items-center gap-0.5 text-xs">
                          <button type="button" onClick={() => view(f)} title={`Xem ${f.file_name}${f.size ? ` (${formatSize(f.size)})` : ""}`} className="min-w-0 flex-1 truncate rounded px-1 py-1 text-left font-medium text-[var(--link)] hover:underline">
                            {f.file_name}
                          </button>
                          <IconBtn icon="download" label={`Tải về ${f.file_name}`} onClick={() => download(f)} />
                          {canWrite &&
                            (confirm === f.id ? (
                              <>
                                <button type="button" onClick={() => removeFile(f)} className="rounded bg-[var(--danger)] px-1.5 py-1 text-[11px] font-semibold whitespace-nowrap text-white">
                                  Xoá
                                </button>
                                <button type="button" onClick={() => setConfirm(null)} className="rounded px-1.5 py-1 text-[11px] font-semibold hover:bg-[var(--surface-2)]">
                                  Không
                                </button>
                              </>
                            ) : (
                              <IconBtn icon="trash" label={`Xoá ${f.file_name}`} danger onClick={() => setConfirm(f.id)} />
                            ))}
                        </div>
                      ))}
                      {canWrite && (
                        <label className={cx("inline-flex min-h-7 w-fit cursor-pointer items-center gap-1 rounded px-1 text-xs font-semibold text-[var(--accent)] hover:bg-[var(--accent-soft)]", busy === key && "pointer-events-none opacity-60")}>
                          <Icon name="upload" className="size-3.5" />
                          {busy === key ? "Đang tải…" : "Tải PDF"}
                          <input type="file" accept=".pdf,application/pdf" multiple className="sr-only" disabled={busy === key} aria-label={`Tải file PDF ${k.label} — ${r.supplierName} ${dotLabel(r.dot)}`} onChange={(e) => upload(r, k.key, e.currentTarget)} />
                        </label>
                      )}
                    </div>
                  );
                })}
                {canWrite ? (
                  <div className="flex items-center gap-0.5 md:w-[4.75rem] md:justify-end">
                    <IconBtn icon="pencil" label={`Sửa hồ sơ ${r.supplierName} ${dotLabel(r.dot)}`} onClick={() => setDialog({ row: r })} />
                    {confirm === `d:${r.id}` ? (
                      <>
                        <button type="button" onClick={() => removeDossier(r)} className="rounded bg-[var(--danger)] px-1.5 py-1 text-[11px] font-semibold whitespace-nowrap text-white">
                          Xoá hồ sơ
                        </button>
                        <button type="button" onClick={() => setConfirm(null)} className="rounded px-1.5 py-1 text-[11px] font-semibold hover:bg-[var(--surface-2)]">
                          Không
                        </button>
                      </>
                    ) : (
                      <IconBtn icon="trash" label={`Xoá hồ sơ ${r.supplierName} ${dotLabel(r.dot)}`} danger onClick={() => setConfirm(`d:${r.id}`)} />
                    )}
                  </div>
                ) : (
                  <span />
                )}
              </li>
            ))}
          </ul>
        </div>
      )}
      <p className="text-xs text-[var(--muted)]">Mỗi hồ sơ (nhà cung cấp + đợt) có hai nhóm file PDF. “Xem” mở ngay trên trang, “Tải về” lưu file về máy. Tối đa {PAYMENT_MAX_MB} MB mỗi file.</p>

      {busy && !busy.includes(":") && <p className="sr-only" role="status">{busy}</p>}

      {dialog && (
        <DossierDialog
          row={dialog.row}
          suppliers={suppliers}
          onClose={() => setDialog(null)}
          onDone={(text) => {
            setDialog(null);
            setMsg({ tone: "ok", text });
            refresh();
          }}
        />
      )}

      {preview && (
        <Modal title={preview.name} wide onClose={() => setPreview(null)}>
          <div className="flex justify-end border-b border-[var(--line)] px-3 py-1.5">
            <a href={preview.url} target="_blank" rel="noopener" className="inline-flex min-h-9 items-center gap-1.5 rounded-lg px-3 text-sm font-semibold hover:bg-[var(--surface-2)]">
              <Icon name="external" /> Mở tab mới
            </a>
          </div>
          <iframe src={preview.url} title={preview.name} className="min-h-0 w-full flex-1 bg-white" />
        </Modal>
      )}
    </div>
  );
}

/** Thêm hoặc sửa hồ sơ; khi thêm có thể tải luôn file PDF cho hai nhóm */
function DossierDialog({ row, suppliers, onClose, onDone }: { row: DossierRow | null; suppliers: SupplierOption[]; onClose: () => void; onDone: (text: string) => void }) {
  const [supplierText, setSupplierText] = useState(row?.supplierName ?? "");
  const [dot, setDot] = useState(row?.dot ?? "");
  const [err, setErr] = useState("");
  const [busy, setBusy] = useState("");
  const isNew = !!supplierText.trim() && !suppliers.some((x) => fold(x.name.replace(/\s+/g, " ").trim()) === fold(supplierText.replace(/\s+/g, " ").trim()));
  const payRef = useRef<HTMLInputElement>(null);
  const debtRef = useRef<HTMLInputElement>(null);

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    setErr("");
    if (!supplierText.trim()) return setErr("Chưa nhập nhà cung cấp");
    if (!dot.trim()) return setErr("Chưa nhập đợt thanh toán");
    setBusy("Đang lưu hồ sơ…");
    // trùng tên (không phân biệt hoa thường, dấu) với nhà cung cấp có sẵn thì dùng cái có sẵn, chưa có thì thêm mới theo tên đã nhập
    const matched = suppliers.find((x) => fold(x.name.replace(/\s+/g, " ").trim()) === fold(supplierText.replace(/\s+/g, " ").trim()));
    const saved = await saveDossier(row?.id ?? null, matched ? { supplierId: matched.id, dot } : { supplierName: supplierText, dot });
    if (!saved.ok) {
      setBusy("");
      return setErr(saved.message);
    }
    const picks: [FileKind, File[]][] = [
      ["payment", Array.from(payRef.current?.files ?? [])],
      ["debt", Array.from(debtRef.current?.files ?? [])],
    ];
    let warn = "";
    for (const [kind, files] of picks) {
      if (!files.length) continue;
      const r = await uploadPdfs(saved.data.id, kind, files, setBusy);
      if (r.error) warn += `${warn ? " · " : ""}${r.error}`;
    }
    setBusy("");
    if (warn) return onDone(`Đã lưu hồ sơ. Lưu ý: ${warn}. Tải lại file ở dòng hồ sơ.`);
    onDone(row ? "Đã lưu hồ sơ" : "Đã thêm hồ sơ");
  }

  return (
    <Modal title={row ? "Sửa hồ sơ thanh toán" : "Thêm hồ sơ thanh toán"} onClose={busy ? () => undefined : onClose}>
      <form onSubmit={submit} className="flex flex-col gap-3 p-4">
        <label className="flex flex-col gap-1.5 text-[13px] font-medium text-[var(--muted)]">
          Nhà cung cấp *
          <input value={supplierText} onChange={(e) => setSupplierText(e.target.value)} list="payment-suppliers" required autoComplete="off" placeholder="Gõ để chọn nhà cung cấp, hoặc nhập tên mới" className={inputCls} autoFocus />
          <datalist id="payment-suppliers">
            {suppliers.map((s) => (
              <option key={s.id} value={s.name} />
            ))}
          </datalist>
          {isNew && <span className="text-xs font-normal text-[var(--accent)]">Chưa có trong danh mục: sẽ thêm “{supplierText.trim()}” làm nhà cung cấp mới.</span>}
        </label>
        <label className="flex flex-col gap-1.5 text-[13px] font-medium text-[var(--muted)]">
          Đợt thanh toán *
          <input value={dot} onChange={(e) => setDot(e.target.value)} required maxLength={40} placeholder="vd: 30" className={inputCls} />
        </label>
        {!row && (
          <>
            <label className="flex flex-col gap-1.5 text-[13px] font-medium text-[var(--muted)]">
              File Hồ sơ thanh toán (PDF, chọn nhiều file được)
              <input ref={payRef} type="file" accept=".pdf,application/pdf" multiple className={inputCls} />
            </label>
            <label className="flex flex-col gap-1.5 text-[13px] font-medium text-[var(--muted)]">
              File Hồ sơ báo nợ (PDF, chọn nhiều file được)
              <input ref={debtRef} type="file" accept=".pdf,application/pdf" multiple className={inputCls} />
            </label>
          </>
        )}
        {row && <p className="text-xs text-[var(--muted)]">Thêm hoặc xoá file PDF ngay trong danh sách hồ sơ.</p>}
        {err && <Alert>{err}</Alert>}
        {busy && <Alert tone="warn">{busy}</Alert>}
        <div className="flex justify-end gap-2">
          <Button type="button" onClick={onClose} disabled={!!busy}>
            Huỷ
          </Button>
          <Button type="submit" variant="primary" disabled={!!busy}>
            {row ? "Lưu" : "Thêm hồ sơ"}
          </Button>
        </div>
      </form>
    </Modal>
  );
}
