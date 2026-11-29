"use client";
import { useRef, useState } from "react";
import JSZip from "jszip";
import { supabaseBrowser } from "@/lib/supabase/client";
import { buildPayload, entriesFromFiles, entriesFromZip } from "@/lib/tracking/build-payload";
import { TrackingFileError, type TrackingPayload } from "@/lib/tracking/types";
import { vi } from "@/lib/i18n/vi";
import { Icon } from "@/components/icons";
import { Alert, buttonCls } from "@/components/ui";

const BUCKET = "tracking-imports";

/** Đóng gói các file chọn rời thành một .zip để lưu làm file gốc của lần nạp */
async function asZip(files: File[]): Promise<Blob> {
  const z = new JSZip();
  for (const f of files) z.file(f.name, await f.arrayBuffer());
  return z.generateAsync({ type: "blob", compression: "DEFLATE" });
}

/**
 * Chọn file nén thư mục "Du lieu luy ke" (hoặc nhiều file .csv/.json), đọc ngay trên trình duyệt,
 * lưu file gốc vào Storage rồi trả payload để xem trước.
 */
export function TrackingDropzone({
  busy,
  onPayload,
}: {
  busy: boolean;
  onPayload: (p: TrackingPayload) => void;
}) {
  const ref = useRef<HTMLInputElement>(null);
  const [step, setStep] = useState("");
  const [err, setErr] = useState<string | null>(null);

  async function pick(list: FileList | null) {
    const files = Array.from(list ?? []);
    if (!files.length) return;
    setErr(null);
    try {
      setStep("Đang đọc file…");
      const zip = files.length === 1 && /\.zip$/i.test(files[0].name) ? files[0] : null;
      const entries = zip ? await entriesFromZip(await zip.arrayBuffer()) : entriesFromFiles(files);
      const fileName = zip ? zip.name : `${files.length} file`;
      const payload = await buildPayload(entries, fileName);

      setStep("Đang lưu file gốc…");
      const sb = supabaseBrowser();
      const { data: u } = await sb.auth.getUser();
      if (u.user) {
        const safe = (zip?.name ?? "tracking.zip").normalize("NFD").replace(/[^\w.-]+/g, "_");
        const path = `${u.user.id}/${Date.now()}-${safe}`;
        const { error } = await sb.storage
          .from(BUCKET)
          .upload(path, zip ?? (await asZip(files)), { contentType: "application/zip" });
        if (!error) payload.storagePath = path;
        else
          payload.warnings.push({
            file: fileName,
            code: "upload_failed",
            message: "Không lưu được file gốc lên máy chủ; dữ liệu vẫn nạp được",
          });
      }
      setStep("Đang so sánh với dữ liệu đã nạp…");
      onPayload(payload);
    } catch (e) {
      if (e instanceof TrackingFileError) setErr(`${vi.errors[e.code]}: ${e.detail}`);
      else setErr("Không đọc được file. Hãy chọn file .zip của thư mục Du lieu luy ke hoặc các file .csv/.json.");
      console.error(e);
    } finally {
      setStep("");
      if (ref.current) ref.current.value = "";
    }
  }

  const working = busy || !!step;
  return (
    <div className="flex flex-col gap-3">
      <label
        className={buttonCls(
          "primary",
          working ? "pointer-events-none w-fit opacity-60" : "w-fit cursor-pointer",
        )}
      >
        <Icon name="upload" />
        {working ? step || "Đang xử lý…" : "Chọn file tracking (.zip, .csv, .json)"}
        <input
          ref={ref}
          type="file"
          multiple
          accept=".zip,.csv,.json,application/zip,text/csv,application/json"
          className="sr-only"
          disabled={working}
          onChange={(e) => pick(e.target.files)}
        />
      </label>
      <p className="text-xs text-[var(--muted)]">
        Nén cả thư mục <b>Du lieu luy ke</b> thành .zip rồi chọn file đó, hoặc chọn nhiều file cùng
        lúc. App tự lấy phiên bản <b>_vNN</b> lớn nhất của mỗi loại, bỏ qua file sao lưu và thư mục
        lưu trữ. File gốc trên máy không bị sửa.
      </p>
      {err && <Alert>{err}</Alert>}
    </div>
  );
}
