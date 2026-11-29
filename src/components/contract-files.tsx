"use client";
import { useRef, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { supabaseBrowser } from "@/lib/supabase/client";
import { ACCEPT, MAX_FILE_MB, formatSize, mimeOf, storagePath } from "@/lib/attachments";
import { cancelContract, deleteContractFile } from "@/lib/actions/contracts";
import { formatDate } from "@/lib/format";
import { Icon } from "@/components/icons";
import { Alert, Button, Card, Field, SectionTitle, inputCls } from "@/components/ui";

const BUCKET = "contract-files";
export type ContractFile = { id: string; file_name: string; mime: string; size: number; storage_path: string; uploaded_at: string };

/** File scan hợp đồng: tải thẳng từ trình duyệt lên Storage (thư mục theo id hợp đồng), mở bằng link tạm, xoá chỉ đánh dấu */
export function ContractFiles({ contractId, items, canWrite }: { contractId: string; items: ContractFile[]; canWrite: boolean }) {
  const router = useRouter();
  const [busy, setBusy] = useState("");
  const [msg, setMsg] = useState<{ tone: "error" | "ok"; text: string } | null>(null);
  const [pending, start] = useTransition();
  const fileRef = useRef<HTMLInputElement>(null);

  async function upload(files: FileList | null) {
    if (!files?.length) return;
    setMsg(null);
    const tooBig = Array.from(files).find((f) => f.size > MAX_FILE_MB * 1024 * 1024);
    if (tooBig) return setMsg({ tone: "error", text: `File “${tooBig.name}” lớn hơn ${MAX_FILE_MB} MB, chưa tải lên.` });
    const sb = supabaseBrowser();
    let done = 0;
    for (const f of Array.from(files)) {
      setBusy(`Đang tải ${done + 1}/${files.length}: ${f.name}`);
      const path = storagePath(contractId, f.name);
      const mime = mimeOf(f.name, f.type);
      // ghi file vào Storage trước rồi mới ghi dòng; policy chỉ cho đường dẫn bắt đầu bằng id hợp đồng
      const up = await sb.storage.from(BUCKET).upload(path, new Blob([f], { type: mime }), { contentType: mime, upsert: false });
      if (up.error) {
        setBusy("");
        return setMsg({ tone: "error", text: `Không tải được “${f.name}”: ${up.error.message}` });
      }
      const ins = await sb
        .from("supplier_contract_files")
        .insert({ contract_id: contractId, storage_path: path, file_name: f.name, mime, size: f.size });
      if (ins.error) {
        setBusy("");
        return setMsg({ tone: "error", text: `Không lưu được “${f.name}”: ${ins.error.message}` });
      }
      done++;
    }
    setBusy("");
    if (fileRef.current) fileRef.current.value = "";
    setMsg({ tone: "ok", text: `Đã tải ${done} file` });
    router.refresh();
  }

  async function open(f: ContractFile) {
    const { data, error } = await supabaseBrowser().storage.from(BUCKET).createSignedUrl(f.storage_path, 600);
    if (error || !data) return setMsg({ tone: "error", text: "Không mở được file, hãy thử lại" });
    window.open(data.signedUrl, "_blank", "noopener");
  }

  function remove(f: ContractFile) {
    if (!window.confirm(`Xoá file “${f.file_name}” khỏi hợp đồng?`)) return;
    start(async () => {
      const res = await deleteContractFile(f.id, contractId);
      setMsg(res.ok ? { tone: "ok", text: `Đã xoá “${f.file_name}”` } : { tone: "error", text: res.message });
      if (res.ok) router.refresh();
    });
  }

  return (
    <Card>
      <SectionTitle aside={`${items.length} file`}>File scan hợp đồng</SectionTitle>
      {items.length === 0 ? (
        <p className="text-sm text-[var(--muted)]">Chưa có file scan.</p>
      ) : (
        <ul className="flex flex-col divide-y divide-[var(--line)]">
          {items.map((f) => (
            <li key={f.id} className="flex items-center gap-2 py-2">
              <Icon name="file" className="size-4 shrink-0 text-[var(--muted)]" />
              <button type="button" className="min-w-0 flex-1 truncate text-left text-sm hover:underline" onClick={() => open(f)}>
                {f.file_name}
              </button>
              <span className="num shrink-0 text-xs text-[var(--muted)]">
                {formatSize(f.size)} · {formatDate(f.uploaded_at)}
              </span>
              {canWrite && (
                <Button type="button" variant="ghost" aria-label={`Xoá ${f.file_name}`} disabled={pending} onClick={() => remove(f)}>
                  <Icon name="trash" />
                </Button>
              )}
            </li>
          ))}
        </ul>
      )}
      {canWrite && (
        <div className="mt-3 flex flex-wrap items-center gap-2">
          <Button type="button" icon="upload" disabled={!!busy} onClick={() => fileRef.current?.click()}>
            Tải file lên
          </Button>
          <input ref={fileRef} type="file" multiple accept={ACCEPT} className="hidden" onChange={(e) => upload(e.target.files)} />
          {busy && <span className="text-sm text-[var(--muted)]">{busy}</span>}
        </div>
      )}
      {msg && (
        <div className="mt-3">
          <Alert tone={msg.tone}>{msg.text}</Alert>
        </div>
      )}
    </Card>
  );
}

/** Nút huỷ hợp đồng (huỷ mềm, bắt buộc lý do) */
export function CancelContract({ contractId, contractNo }: { contractId: string; contractNo: string }) {
  const router = useRouter();
  const [openForm, setOpenForm] = useState(false);
  const [reason, setReason] = useState("");
  const [err, setErr] = useState("");
  const [pending, start] = useTransition();
  if (!openForm)
    return (
      <Button type="button" variant="danger" icon="ban" onClick={() => setOpenForm(true)}>
        Huỷ hợp đồng
      </Button>
    );
  return (
    <form
      className="flex w-full flex-col gap-2 rounded-lg border border-red-500/30 p-3 sm:w-auto"
      onSubmit={(e) => {
        e.preventDefault();
        setErr("");
        start(async () => {
          const res = await cancelContract(contractId, reason);
          if (!res.ok) return setErr(res.message);
          setOpenForm(false);
          router.refresh();
        });
      }}
    >
      <Field label={`Lý do huỷ hợp đồng ${contractNo}`}>
        <input className={inputCls} value={reason} onChange={(e) => setReason(e.target.value)} required autoFocus />
      </Field>
      {err && <Alert>{err}</Alert>}
      <div className="flex justify-end gap-2">
        <Button type="button" onClick={() => setOpenForm(false)}>
          Thôi
        </Button>
        <Button type="submit" variant="danger" disabled={pending}>
          {pending ? "Đang huỷ…" : "Xác nhận huỷ"}
        </Button>
      </div>
    </form>
  );
}
