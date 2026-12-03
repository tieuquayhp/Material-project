"use client";
import { useRef, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { supabaseBrowser } from "@/lib/supabase/client";
import { ACCEPT, MAX_FILE_MB, formatSize, mimeOf, storagePath } from "@/lib/attachments";
import { addDocFiles, deleteDoc, removeDocFile, saveDoc } from "@/lib/actions/docs";
import { DOC_FILE_BUCKET, type DocFile, type DocKind } from "@/lib/docs";
import { formatDate } from "@/lib/format";
import { Icon } from "@/components/icons";
import { ConfirmDelete } from "@/components/confirm-delete";
import { Alert, Button, Card, Field, SectionTitle, inputCls } from "@/components/ui";

export type DocInitial = {
  id?: string;
  no: string;
  date: string; // ngày đến (den) hoặc ngày phát hành (di)
  issuer: string;
  issuedDate: string;
  code: string;
  content: string;
  recipients: string[];
  files: DocFile[];
};

/** Thêm / sửa văn bản đến–đi. Tệp chọn xong được tải lên sau khi lưu văn bản (thư mục kho theo mã văn bản). */
export function DocForm({ kind, initial, options }: { kind: DocKind; initial: DocInitial; options: string[] }) {
  const router = useRouter();
  const [f, setF] = useState(initial);
  const [pick, setPick] = useState<File[]>([]);
  const [recipientInput, setRecipientInput] = useState("");
  const [msg, setMsg] = useState<{ tone: "error" | "ok"; text: string } | null>(null);
  const [busy, setBusy] = useState("");
  const [pending, start] = useTransition();
  const fileRef = useRef<HTMLInputElement>(null);
  const set = <K extends keyof DocInitial>(k: K, v: DocInitial[K]) => setF((x) => ({ ...x, [k]: v }));

  const addRecipient = (raw: string) => {
    const v = raw.replace(/,/g, "").trim();
    if (v && !f.recipients.includes(v)) set("recipients", [...f.recipients, v]);
    setRecipientInput("");
  };

  function onPick(list: FileList | null) {
    const files = Array.from(list ?? []);
    const big = files.find((x) => x.size > MAX_FILE_MB * 1024 * 1024);
    if (big) return setMsg({ tone: "error", text: `Tệp “${big.name}” lớn hơn ${MAX_FILE_MB} MB.` });
    setMsg(null);
    setPick((p) => [...p, ...files]);
    if (fileRef.current) fileRef.current.value = "";
  }

  async function uploadAll(docId: string) {
    const sb = supabaseBrowser();
    const done: { path: string; name: string; mime: string; size: number }[] = [];
    for (const [i, file] of pick.entries()) {
      setBusy(`Đang tải ${i + 1}/${pick.length}: ${file.name}`);
      const path = storagePath(docId, file.name);
      const mime = mimeOf(file.name, file.type);
      const up = await sb.storage.from(DOC_FILE_BUCKET).upload(path, new Blob([file], { type: mime }), { contentType: mime, upsert: false });
      if (up.error) throw new Error(`Không tải được “${file.name}”: ${up.error.message}`);
      done.push({ path, name: file.name, mime, size: file.size });
    }
    if (done.length) {
      const res = await addDocFiles(kind, docId, done);
      if (!res.ok) throw new Error(res.message);
    }
  }

  function submit(e: React.FormEvent) {
    e.preventDefault();
    setMsg(null);
    const pendingRecipient = recipientInput.replace(/,/g, "").trim();
    const recipients = pendingRecipient && !f.recipients.includes(pendingRecipient) ? [...f.recipients, pendingRecipient] : f.recipients;
    const payload =
      kind === "den"
        ? { no: f.no, receivedDate: f.date, issuer: f.issuer, issuedDate: f.issuedDate, code: f.code, content: f.content }
        : { no: f.no, issuedDate: f.date, code: f.code, content: f.content, recipients };
    start(async () => {
      const res = await saveDoc(kind, initial.id ?? null, payload);
      if (!res.ok) return setMsg({ tone: "error", text: res.message });
      try {
        await uploadAll(res.data.id);
      } catch (err) {
        setBusy("");
        // văn bản đã lưu; chuyển sang trang sửa để thử tải lại tệp
        router.replace(`/van-ban/${kind}/${res.data.id}`);
        return setMsg({ tone: "error", text: `Đã lưu văn bản nhưng ${(err as Error).message}` });
      }
      setBusy("");
      router.push(`/van-ban/${kind}`);
      router.refresh();
    });
  }

  async function open(file: DocFile) {
    const { data, error } = await supabaseBrowser().storage.from(DOC_FILE_BUCKET).createSignedUrl(file.storage_path, 600);
    if (error || !data) return setMsg({ tone: "error", text: "Không mở được tệp, hãy thử lại" });
    window.open(data.signedUrl, "_blank", "noopener");
  }

  function dropFile(file: DocFile) {
    if (!window.confirm(`Bỏ tệp “${file.file_name}” khỏi văn bản?`)) return;
    start(async () => {
      const res = await removeDocFile(file.id);
      if (!res.ok) return setMsg({ tone: "error", text: res.message });
      setF((x) => ({ ...x, files: x.files.filter((y) => y.id !== file.id) }));
    });
  }

  const listId = `doc-options-${kind}`;
  return (
    <form onSubmit={submit} className="flex flex-col gap-4">
      <Card>
        <SectionTitle>Thông tin văn bản</SectionTitle>
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
          <Field label="Số công văn *" hint="Tự gợi ý số tiếp theo; sửa tay được (không trùng)">
            <input className={inputCls} name="no" inputMode="numeric" pattern="[0-9]*" required value={f.no} onChange={(e) => set("no", e.target.value)} />
          </Field>
          <Field label={kind === "den" ? "Ngày phát hành công văn đến *" : "Ngày phát hành công văn đi *"}>
            <input className={inputCls} name="date" type="date" required value={f.date} onChange={(e) => set("date", e.target.value)} />
          </Field>
          {kind === "den" && (
            <>
              <Field label="Đơn vị phát hành công văn đến">
                <input className={inputCls} name="issuer" list={listId} autoComplete="off" placeholder="Chọn hoặc gõ để thêm mới" value={f.issuer} onChange={(e) => set("issuer", e.target.value)} />
              </Field>
              <Field label="Ngày phát hành">
                <input className={inputCls} name="issuedDate" type="date" value={f.issuedDate} onChange={(e) => set("issuedDate", e.target.value)} />
              </Field>
            </>
          )}
          <Field label="Mã công văn">
            <input className={inputCls} name="code" value={f.code} onChange={(e) => set("code", e.target.value)} />
          </Field>
          <Field label="Nội dung công văn *" className="sm:col-span-2">
            <textarea className={`${inputCls} min-h-24`} name="content" required value={f.content} onChange={(e) => set("content", e.target.value)} />
          </Field>
          {kind === "di" && (
            <Field label="Nơi nhận" className="sm:col-span-2" hint="Nhập tên đơn vị rồi nhấn Enter hoặc dấu phẩy để thêm">
              <div className="flex flex-wrap gap-1.5 rounded-lg border border-[var(--line)] bg-[var(--surface)] p-1.5">
                {f.recipients.map((r) => (
                  <span key={r} className="inline-flex items-center gap-1 rounded-full bg-[var(--surface-2)] px-2.5 py-1 text-sm">
                    {r}
                    <button type="button" aria-label={`Bỏ ${r}`} onClick={() => set("recipients", f.recipients.filter((x) => x !== r))}>
                      ×
                    </button>
                  </span>
                ))}
                <input
                  className="min-h-8 min-w-40 flex-1 bg-transparent px-1.5 text-base outline-none sm:text-sm"
                  list={listId}
                  autoComplete="off"
                  aria-label="Thêm nơi nhận"
                  placeholder={f.recipients.length ? "" : "Chọn hoặc gõ để thêm mới"}
                  value={recipientInput}
                  onChange={(e) => {
                    const v = e.target.value;
                    // chọn từ gợi ý (datalist) hoặc gõ dấu phẩy → thêm luôn
                    if (options.includes(v) || v.endsWith(",")) addRecipient(v);
                    else setRecipientInput(v);
                  }}
                  onKeyDown={(e) => {
                    if (e.key === "Enter" && recipientInput.trim()) {
                      e.preventDefault();
                      addRecipient(recipientInput);
                    }
                  }}
                />
              </div>
            </Field>
          )}
        </div>
        <datalist id={listId}>
          {options.map((o) => (
            <option key={o} value={o} />
          ))}
        </datalist>
      </Card>

      <Card>
        <SectionTitle aside={`${f.files.length + pick.length} tệp`}>Tệp đính kèm</SectionTitle>
        <ul className="flex flex-col divide-y divide-[var(--line)]">
          {f.files.map((file) => (
            <li key={file.id} className="flex items-center gap-2 py-2">
              <Icon name="file" className="size-4 shrink-0 text-[var(--muted)]" />
              <button type="button" className="min-w-0 flex-1 truncate text-left text-sm hover:underline" onClick={() => open(file)}>
                {file.file_name}
              </button>
              <span className="num shrink-0 text-xs text-[var(--muted)]">
                {formatSize(file.size)} · {formatDate(file.uploaded_at)}
              </span>
              <Button type="button" variant="ghost" aria-label={`Bỏ ${file.file_name}`} disabled={pending} onClick={() => dropFile(file)}>
                <Icon name="trash" />
              </Button>
            </li>
          ))}
          {pick.map((file, i) => (
            <li key={`${file.name}-${i}`} className="flex items-center gap-2 py-2">
              <Icon name="upload" className="size-4 shrink-0 text-[var(--muted)]" />
              <span className="min-w-0 flex-1 truncate text-sm">{file.name}</span>
              <span className="num shrink-0 text-xs text-[var(--muted)]">{formatSize(file.size)} · chờ tải lên khi lưu</span>
              <Button type="button" variant="ghost" aria-label={`Bỏ ${file.name}`} onClick={() => setPick((p) => p.filter((_, j) => j !== i))}>
                <Icon name="trash" />
              </Button>
            </li>
          ))}
        </ul>
        <div className="mt-3 flex flex-wrap items-center gap-2">
          <Button type="button" icon="upload" onClick={() => fileRef.current?.click()}>
            Chọn tệp
          </Button>
          <input ref={fileRef} type="file" multiple accept={ACCEPT} className="hidden" onChange={(e) => onPick(e.target.files)} />
          <span className="text-xs text-[var(--muted)]">Tối đa {MAX_FILE_MB} MB mỗi tệp (PDF, ảnh, Word, Excel)</span>
        </div>
      </Card>

      {busy && <p className="text-sm text-[var(--muted)]">{busy}</p>}
      {msg && <Alert tone={msg.tone}>{msg.text}</Alert>}
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          {initial.id && (
            <ConfirmDelete
              action={() => deleteDoc(kind, initial.id!)}
              label="Xoá văn bản"
              confirm={`Xoá văn bản số ${initial.no}? Không khôi phục được.`}
              redirectTo={`/van-ban/${kind}`}
            />
          )}
        </div>
        <div className="flex gap-2">
          <Button type="button" onClick={() => router.push(`/van-ban/${kind}`)}>
            Huỷ
          </Button>
          <Button type="submit" variant="primary" icon="check" disabled={pending}>
            {pending ? "Đang lưu…" : "Lưu"}
          </Button>
        </div>
      </div>
    </form>
  );
}
