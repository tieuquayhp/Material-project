"use client";
import { useState, useTransition } from "react";
import { getTrackingImportFile } from "@/lib/actions/tracking";
import { Icon } from "@/components/icons";

/** Tải lại file gốc của một lần nạp (đường dẫn ký 5 phút) */
export function DownloadImportFile({ id }: { id: number }) {
  const [pending, start] = useTransition();
  const [err, setErr] = useState("");
  return (
    <span className="inline-flex flex-col items-end">
      <button
        type="button"
        disabled={pending}
        className="inline-flex min-h-10 items-center gap-1 text-sm text-[var(--link)] underline-offset-2 hover:underline disabled:opacity-50"
        onClick={() =>
          start(async () => {
            setErr("");
            const r = await getTrackingImportFile(id);
            if (!r.ok) return setErr(r.message);
            window.location.href = r.data;
          })
        }
      >
        <Icon name="download" /> File gốc
      </button>
      {err && <span className="text-xs text-red-700 dark:text-red-300">{err}</span>}
    </span>
  );
}
