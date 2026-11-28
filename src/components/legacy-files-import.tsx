"use client";
import { useState } from "react";
import JSZip from "jszip";
import { supabaseBrowser } from "@/lib/supabase/client";
import { ATTACHMENT_SLOTS, mimeOf, storagePath } from "@/lib/attachments";
import { Icon } from "@/components/icons";
import { Alert, Card } from "@/components/ui";

// Định dạng manifest.json trong file .zip do trang web cũ xuất ra
type Entry = {
  legacy_id: string;
  id: string;
  slot: number;
  name: string;
  type?: string;
  size?: number;
  path: string;
};
type Log = { tone: "ok" | "skip" | "error"; text: string };

export function LegacyFilesImport() {
  const [busy, setBusy] = useState("");
  const [logs, setLogs] = useState<Log[]>([]);
  const [summary, setSummary] = useState<{ ok: number; skip: number; error: number } | null>(null);

  async function run(file: File | undefined) {
    if (!file) return;
    setLogs([]);
    setSummary(null);
    const out: Log[] = [];
    const push = (l: Log) => {
      out.push(l);
      setLogs([...out]);
    };
    try {
      setBusy("Đang đọc file .zip…");
      const zip = await JSZip.loadAsync(file);
      const mf = zip.file("manifest.json");
      if (!mf) throw new Error("File .zip không có manifest.json, hãy xuất lại từ trang web cũ");
      const entries = (JSON.parse(await mf.async("string")).files ?? []) as Entry[];
      const sb = supabaseBrowser();

      // ghép mã bản ghi cũ (legacy_id) với phiếu trong app
      const ids = Array.from(new Set(entries.map((e) => e.legacy_id)));
      const reqOf = new Map<string, string>();
      for (let i = 0; i < ids.length; i += 100) {
        const { data, error } = await sb
          .from("requests")
          .select("id, legacy_id")
          .in("legacy_id", ids.slice(i, i + 100));
        if (error) throw new Error(error.message);
        data?.forEach((r) => reqOf.set(r.legacy_id as string, r.id as string));
      }
      // file đã nhập lần trước thì bỏ qua
      const keys = entries.map((e) => `web:${e.id}`);
      const done = new Set<string>();
      for (let i = 0; i < keys.length; i += 100) {
        const { data } = await sb
          .from("attachments")
          .select("legacy_key")
          .in("legacy_key", keys.slice(i, i + 100));
        data?.forEach((a) => done.add(a.legacy_key as string));
      }

      for (const [i, e] of entries.entries()) {
        setBusy(`Đang nhập ${i + 1}/${entries.length}: ${e.name}`);
        const requestId = reqOf.get(e.legacy_id);
        if (!requestId) {
          push({ tone: "error", text: `${e.name}: không tìm thấy phiếu (mã cũ ${e.legacy_id})` });
          continue;
        }
        if (done.has(`web:${e.id}`)) {
          push({ tone: "skip", text: `${e.name}: đã có, bỏ qua` });
          continue;
        }
        const blob = await zip.file(e.path)?.async("blob");
        if (!blob) {
          push({ tone: "error", text: `${e.name}: thiếu dữ liệu file trong .zip` });
          continue;
        }
        const mime = mimeOf(e.name, e.type);
        const path = storagePath(requestId, e.name);
        // Storage lấy kiểu file theo Blob (blob từ .zip không có kiểu) nên phải gắn mime
        const up = await sb.storage
          .from("attachments")
          .upload(path, new Blob([blob], { type: mime }), { contentType: mime });
        if (up.error) {
          push({ tone: "error", text: `${e.name}: ${up.error.message}` });
          continue;
        }
        const ins = await sb.from("attachments").insert({
          request_id: requestId,
          slot: ATTACHMENT_SLOTS[e.slot] ?? "pdn",
          file_name: e.name,
          mime,
          size: blob.size,
          storage_path: path,
          legacy_key: `web:${e.id}`,
        });
        push(
          ins.error
            ? { tone: "error", text: `${e.name}: ${ins.error.message}` }
            : { tone: "ok", text: `${e.name}: đã nhập` },
        );
      }
    } catch (err) {
      push({ tone: "error", text: err instanceof Error ? err.message : "Có lỗi khi đọc file" });
    }
    setBusy("");
    setSummary({
      ok: out.filter((l) => l.tone === "ok").length,
      skip: out.filter((l) => l.tone === "skip").length,
      error: out.filter((l) => l.tone === "error").length,
    });
  }

  return (
    <Card className="flex flex-col gap-3">
      <label
        className={`flex cursor-pointer flex-col items-center gap-1 rounded-lg border-2 border-dashed border-[var(--line)] px-4 py-6 text-center text-sm hover:border-[var(--accent)] ${busy ? "pointer-events-none opacity-60" : ""}`}
      >
        <Icon name="upload" className="size-5 text-[var(--accent)]" />
        <span className="font-semibold" aria-live="polite">
          {busy || "Chọn file .zip đã xuất từ trang web cũ"}
        </span>
        <input
          type="file"
          accept=".zip,application/zip"
          className="sr-only"
          disabled={!!busy}
          onChange={(e) => run(e.target.files?.[0])}
        />
      </label>
      {summary && (
        <Alert tone={summary.error ? "warn" : "ok"}>
          Đã nhập {summary.ok} file, bỏ qua {summary.skip} file đã có
          {summary.error ? `, lỗi ${summary.error} file (xem danh sách bên dưới)` : ""}.
        </Alert>
      )}
      {logs.length > 0 && (
        <ul className="max-h-80 overflow-auto rounded-lg border border-[var(--line)] text-xs">
          {logs.map((l, i) => (
            <li
              key={i}
              className={`border-b border-[var(--line)] px-3 py-1.5 last:border-0 ${l.tone === "error" ? "text-[var(--danger)]" : l.tone === "skip" ? "text-[var(--muted)]" : ""}`}
            >
              {l.text}
            </li>
          ))}
        </ul>
      )}
    </Card>
  );
}
