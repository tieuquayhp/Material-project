"use client";
import { useEffect, useRef, useState } from "react";
import { useRouter } from "next/navigation";
import { supabaseBrowser } from "@/lib/supabase/client";
import {
  ACCEPT,
  ATTACHMENT_SLOTS,
  MAX_FILE_MB,
  formatSize,
  larkDownloadUrl,
  larkRecordUrl,
  mimeOf,
  previewable,
  slotLabel,
  storagePath,
  type Attachment,
  type AttachmentSlot,
} from "@/lib/attachments";
import { Icon } from "@/components/icons";
import { Alert, Button, Card, cx } from "@/components/ui";

const BUCKET = "attachments";

/** 5 ngăn hồ sơ của một phiếu: tải lên thẳng Storage từ trình duyệt (không qua giới hạn dung lượng của server), xem trước, đánh dấu huỷ */
export function AttachmentsPanel({
  requestId,
  legacyId,
  items,
  canWrite,
}: {
  requestId: string;
  legacyId: string | null;
  items: Attachment[];
  canWrite: boolean;
}) {
  const router = useRouter();
  const [slot, setSlot] = useState<AttachmentSlot>("pdn");
  const [busy, setBusy] = useState("");
  const [msg, setMsg] = useState<{ tone: "error" | "ok"; text: string } | null>(null);
  const [preview, setPreview] = useState<{ name: string; url: string; mime: string } | null>(null);
  const [confirmId, setConfirmId] = useState<string | null>(null);
  const fileRef = useRef<HTMLInputElement>(null);
  const counts = Object.fromEntries(
    ATTACHMENT_SLOTS.map((s) => [s, items.filter((a) => a.slot === s).length]),
  );
  const list = items.filter((a) => a.slot === slot);

  useEffect(() => {
    if (!preview) return;
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && setPreview(null);
    window.addEventListener("keydown", onKey);
    return () => {
      window.removeEventListener("keydown", onKey);
      URL.revokeObjectURL(preview.url); // giải phóng bản file tạm khi đóng hoặc mở file khác
    };
  }, [preview]);

  async function upload(files: FileList | null) {
    if (!files?.length) return;
    setMsg(null);
    const tooBig = Array.from(files).find((f) => f.size > MAX_FILE_MB * 1024 * 1024);
    if (tooBig)
      return setMsg({
        tone: "error",
        text: `File “${tooBig.name}” lớn hơn ${MAX_FILE_MB} MB, chưa tải lên.`,
      });
    const sb = supabaseBrowser();
    let done = 0;
    for (const f of Array.from(files)) {
      setBusy(`Đang tải ${done + 1}/${files.length}: ${f.name}`);
      const path = storagePath(requestId, f.name);
      const mime = mimeOf(f.name, f.type);
      // ghi file vào Storage trước, rồi mới ghi dòng hồ sơ; policy kiểm quyền theo công ty của phiếu
      const up = await sb.storage
        .from(BUCKET)
        // Storage lấy kiểu file theo chính Blob, nên gắn lại mime để trình duyệt xem được trực tiếp
        .upload(path, new Blob([f], { type: mime }), { contentType: mime, upsert: false });
      if (up.error) {
        setBusy("");
        return setMsg({ tone: "error", text: `Không tải được “${f.name}”: ${up.error.message}` });
      }
      const ins = await sb.from("attachments").insert({
        request_id: requestId,
        slot,
        file_name: f.name,
        mime,
        size: f.size,
        storage_path: path,
      });
      if (ins.error) {
        setBusy("");
        return setMsg({
          tone: "error",
          text: `Không lưu được hồ sơ “${f.name}”: ${ins.error.message}`,
        });
      }
      done++;
    }
    setBusy("");
    if (fileRef.current) fileRef.current.value = "";
    setMsg({ tone: "ok", text: `Đã tải ${done} file vào ngăn ${slotLabel(slot)}` });
    router.refresh();
  }

  async function signedUrl(a: Attachment, download = false) {
    const { data, error } = await supabaseBrowser()
      .storage.from(BUCKET)
      .createSignedUrl(a.storage_path!, 600, download ? { download: a.file_name } : undefined);
    if (error || !data) {
      setMsg({ tone: "error", text: "Không mở được file, hãy thử lại" });
      return null;
    }
    return data.signedUrl;
  }

  async function open(a: Attachment) {
    const url = await signedUrl(a);
    if (!url) return;
    if (!previewable(a.mime)) return void window.open(url, "_blank", "noopener");
    // file cũ có thể lưu kiểu application/octet-stream khiến trình duyệt bắt tải về;
    // tải về bộ nhớ rồi gắn đúng kiểu để xem ngay trong trang
    setBusy(`Đang mở ${a.file_name}`);
    try {
      const res = await fetch(url);
      if (!res.ok) throw new Error(String(res.status));
      const blob = new Blob([await res.blob()], { type: a.mime });
      setPreview({ name: a.file_name, url: URL.createObjectURL(blob), mime: a.mime });
    } catch {
      setMsg({ tone: "error", text: "Không mở được file, hãy thử lại" });
    } finally {
      setBusy("");
    }
  }

  const closePreview = () => setPreview(null);

  async function remove(a: Attachment) {
    const sb = supabaseBrowser();
    const { data: auth } = await sb.auth.getUser();
    // không xoá hẳn: đánh dấu huỷ để còn dấu vết trong nhật ký
    const { error } = await sb
      .from("attachments")
      .update({ removed_at: new Date().toISOString(), removed_by: auth.user?.id })
      .eq("id", a.id);
    setConfirmId(null);
    if (error) return setMsg({ tone: "error", text: "Không xoá được file này" });
    setMsg({ tone: "ok", text: `Đã xoá “${a.file_name}”` });
    router.refresh();
  }

  return (
    <Card flush>
      <div className="flex items-center justify-between gap-2 border-b border-[var(--line)] px-4 py-3">
        <h2 className="flex items-center gap-2 text-base font-semibold">
          <Icon name="clip" /> Hồ sơ đính kèm
        </h2>
        <span className="num text-xs text-[var(--muted)]">{items.length} file</span>
      </div>

      <div
        role="tablist"
        aria-label="Ngăn hồ sơ"
        className="flex gap-1 overflow-x-auto border-b border-[var(--line)] px-2 pt-2"
      >
        {ATTACHMENT_SLOTS.map((s) => (
          <button
            key={s}
            role="tab"
            type="button"
            aria-selected={slot === s}
            onClick={() => setSlot(s)}
            className={cx(
              "-mb-px inline-flex min-h-10 shrink-0 items-center gap-1.5 border-b-2 px-3 text-sm font-semibold whitespace-nowrap transition-colors",
              slot === s
                ? "border-[var(--accent)] text-[var(--accent)]"
                : "border-transparent text-[var(--muted)] hover:text-[var(--fg)]",
            )}
          >
            {slotLabel(s)}
            {counts[s] > 0 && (
              <span className="num rounded-full bg-[var(--surface-2)] px-1.5 text-[11px] leading-5 text-[var(--fg)]">
                {counts[s]}
              </span>
            )}
          </button>
        ))}
      </div>

      <div role="tabpanel" className="flex flex-col gap-3 p-4">
        {list.length === 0 ? (
          <p className="text-sm text-[var(--muted)]">Ngăn {slotLabel(slot)} chưa có file.</p>
        ) : (
          <ul className="flex flex-col divide-y divide-[var(--line)] rounded-lg border border-[var(--line)]">
            {list.map((a) => (
              <li
                key={a.id}
                className="flex flex-wrap items-center gap-x-3 gap-y-2 px-3 py-2.5 text-sm"
              >
                <div className="min-w-0 flex-1 basis-52">
                  <p className="font-medium break-words">{a.file_name}</p>
                  <p className="num text-xs text-[var(--muted)]">
                    {a.source === "lark" ? "Từ Lark" : formatSize(a.size)}
                    {a.source === "app" &&
                      ` · ${new Date(a.created_at).toLocaleDateString("vi-VN", { timeZone: "Asia/Ho_Chi_Minh" })}`}
                  </p>
                </div>
                <div className="flex flex-wrap gap-2">
                  {a.storage_path ? (
                    <>
                      <Button
                        type="button"
                        icon={previewable(a.mime) ? "eye" : "external"}
                        className="min-h-9 px-3"
                        onClick={() => open(a)}
                      >
                        {previewable(a.mime) ? "Xem" : "Mở"}
                      </Button>
                      <Button
                        type="button"
                        icon="download"
                        className="min-h-9 px-3"
                        onClick={async () => {
                          const u = await signedUrl(a, true);
                          if (u) window.location.href = u;
                        }}
                      >
                        Tải về
                      </Button>
                    </>
                  ) : (
                    a.lark_token && (
                      <>
                        {legacyId && (
                          <a
                            href={larkRecordUrl(legacyId)}
                            target="_blank"
                            rel="noopener"
                            className={cx(
                              "inline-flex min-h-9 items-center gap-2 rounded-lg border border-[var(--line)] px-3 text-sm font-semibold hover:bg-[var(--surface-2)]",
                            )}
                          >
                            <Icon name="external" /> Xem trên Lark
                          </a>
                        )}
                        <a
                          href={larkDownloadUrl(a.lark_token)}
                          target="_blank"
                          rel="noopener"
                          className="inline-flex min-h-9 items-center gap-2 rounded-lg border border-[var(--line)] px-3 text-sm font-semibold hover:bg-[var(--surface-2)]"
                        >
                          <Icon name="download" /> Tải từ Lark
                        </a>
                      </>
                    )
                  )}
                  {canWrite &&
                    (confirmId === a.id ? (
                      <>
                        <Button
                          type="button"
                          variant="danger"
                          className="min-h-9 px-3"
                          onClick={() => remove(a)}
                        >
                          Xác nhận xoá
                        </Button>
                        <Button
                          type="button"
                          className="min-h-9 px-3"
                          onClick={() => setConfirmId(null)}
                        >
                          Không
                        </Button>
                      </>
                    ) : (
                      <Button
                        type="button"
                        variant="danger"
                        icon="trash"
                        className="min-h-9 px-3"
                        aria-label={`Xoá ${a.file_name}`}
                        onClick={() => setConfirmId(a.id)}
                      />
                    ))}
                </div>
              </li>
            ))}
          </ul>
        )}
        {items.some((a) => a.source === "lark") && slot === "pdn" && (
          <p className="text-xs text-[var(--muted)]">
            File từ Lark cần đăng nhập Lark trên trình duyệt này mới mở được.
          </p>
        )}

        {canWrite && (
          <label
            className={cx(
              "flex cursor-pointer flex-col items-center gap-1 rounded-lg border-2 border-dashed border-[var(--line)] px-4 py-5 text-center text-sm transition-colors hover:border-[var(--accent)] hover:bg-[var(--accent-soft)]/40",
              busy && "pointer-events-none opacity-60",
            )}
            onDragOver={(e) => e.preventDefault()}
            onDrop={(e) => {
              e.preventDefault();
              upload(e.dataTransfer.files);
            }}
          >
            <Icon name="upload" className="size-5 text-[var(--accent)]" />
            <span className="font-semibold">{busy || `Tải file vào ngăn ${slotLabel(slot)}`}</span>
            <span className="text-xs text-[var(--muted)]">
              PDF, ảnh, Excel, Word · tối đa {MAX_FILE_MB} MB/file · chọn được nhiều file
            </span>
            <input
              ref={fileRef}
              type="file"
              multiple
              accept={ACCEPT}
              className="sr-only"
              onChange={(e) => upload(e.target.files)}
              disabled={!!busy}
            />
          </label>
        )}
        {msg && <Alert tone={msg.tone}>{msg.text}</Alert>}
      </div>

      {preview && (
        <div
          role="dialog"
          aria-modal="true"
          aria-label={preview.name}
          className="fixed inset-0 z-50 flex flex-col bg-black/70 p-2 sm:p-6"
          onClick={closePreview}
        >
          <div
            className="mx-auto flex h-full w-full max-w-5xl flex-col overflow-hidden rounded-xl bg-[var(--surface)]"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="flex items-center gap-2 border-b border-[var(--line)] px-3 py-2">
              <p className="min-w-0 flex-1 truncate text-sm font-semibold">{preview.name}</p>
              <a
                href={preview.url}
                target="_blank"
                rel="noopener"
                className="inline-flex min-h-10 items-center gap-1.5 rounded-lg px-3 text-sm font-semibold hover:bg-[var(--surface-2)]"
              >
                <Icon name="external" /> Mở tab mới
              </a>
              <Button
                type="button"
                icon="x"
                className="px-2.5"
                aria-label="Đóng"
                autoFocus
                onClick={closePreview}
              />
            </div>
            {preview.mime.startsWith("image/") ? (
              // eslint-disable-next-line @next/next/no-img-element
              <img src={preview.url} alt={preview.name} className="min-h-0 flex-1 object-contain" />
            ) : (
              <iframe
                src={preview.url}
                title={preview.name}
                className="min-h-0 w-full flex-1 bg-white"
              />
            )}
          </div>
        </div>
      )}
    </Card>
  );
}
