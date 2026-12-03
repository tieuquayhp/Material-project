"use client";
import { useState } from "react";
import { supabaseBrowser } from "@/lib/supabase/client";
import { formatSize } from "@/lib/attachments";
import { DOC_FILE_BUCKET, type DocFile } from "@/lib/docs";
import { formatDate } from "@/lib/format";
import { Icon } from "@/components/icons";
import { Alert, Card, SectionTitle } from "@/components/ui";

/** Danh sách tệp đính kèm chỉ để xem/tải (người không có quyền ghi) */
export function DocFileLinks({ files }: { files: DocFile[] }) {
  const [err, setErr] = useState("");
  async function open(f: DocFile) {
    const { data, error } = await supabaseBrowser().storage.from(DOC_FILE_BUCKET).createSignedUrl(f.storage_path, 600);
    if (error || !data) return setErr("Không mở được tệp, hãy thử lại");
    window.open(data.signedUrl, "_blank", "noopener");
  }
  return (
    <Card>
      <SectionTitle aside={`${files.length} tệp`}>Tệp đính kèm</SectionTitle>
      {files.length === 0 ? (
        <p className="text-sm text-[var(--muted)]">Chưa có tệp.</p>
      ) : (
        <ul className="flex flex-col divide-y divide-[var(--line)]">
          {files.map((f) => (
            <li key={f.id} className="flex items-center gap-2 py-2">
              <Icon name="file" className="size-4 shrink-0 text-[var(--muted)]" />
              <button type="button" className="min-w-0 flex-1 truncate text-left text-sm hover:underline" onClick={() => open(f)}>
                {f.file_name}
              </button>
              <span className="num shrink-0 text-xs text-[var(--muted)]">
                {formatSize(f.size)} · {formatDate(f.uploaded_at)}
              </span>
            </li>
          ))}
        </ul>
      )}
      {err && <Alert>{err}</Alert>}
    </Card>
  );
}
