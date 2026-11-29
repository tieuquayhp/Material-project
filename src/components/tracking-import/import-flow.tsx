"use client";
import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import {
  applyTrackingImport,
  confirmMaterialMap,
  confirmSupplierMap,
  discardTrackingImport,
  previewTrackingImport,
} from "@/lib/actions/tracking";
import type { TrackingPayload, TrackingPreview } from "@/lib/tracking/types";
import { formatNumber } from "@/lib/format";
import { Alert, Button, Card } from "@/components/ui";
import { TrackingDropzone } from "./dropzone";
import { TrackingPreviewView } from "./preview";
import { MappingEditor, type Option } from "./mapping-editor";

type Msg = { tone: "ok" | "error" | "warn"; text: string } | null;

/** Tải lên → xem trước → ghép → xác nhận/huỷ */
export function TrackingImportFlow({ suppliers, materials }: { suppliers: Option[]; materials: Option[] }) {
  const router = useRouter();
  const [pending, start] = useTransition();
  const [preview, setPreview] = useState<TrackingPreview | null>(null);
  const [fill, setFill] = useState<Record<string, string[]>>({});
  const [makeContract, setMakeContract] = useState<Record<string, boolean>>({});
  const [msg, setMsg] = useState<Msg>(null);

  const accept = (p: TrackingPreview) => {
    setPreview(p);
    // mặc định tick sẵn mọi trường trống có thể điền
    setFill((cur) => Object.fromEntries(p.nccInfo.map((n) => [n.maNcc, cur[n.maNcc] ?? n.fillFields])));
  };

  function onPayload(payload: TrackingPayload) {
    setMsg(null);
    start(async () => {
      const r = await previewTrackingImport(payload);
      if (!r.ok) return setMsg({ tone: "error", text: r.message });
      setFill({});
      accept(r.data);
    });
  }

  function run(fn: () => Promise<{ ok: true; data: TrackingPreview } | { ok: false; message: string }>) {
    setMsg(null);
    start(async () => {
      const r = await fn();
      if (!r.ok) return setMsg({ tone: "error", text: r.message });
      accept(r.data);
    });
  }

  function apply() {
    if (!preview) return;
    setMsg(null);
    start(async () => {
      const r = await applyTrackingImport({
        importId: preview.importId,
        nccInfo: preview.nccInfo.map((n) => ({
          maNcc: n.maNcc,
          fill: (fill[n.maNcc] ?? []).filter((f) => n.fillFields.includes(f)) as (
            | "address"
            | "tax_code"
            | "contact_name"
            | "contract_no"
          )[],
          createContract: !!makeContract[n.maNcc] && !!n.createContract && !n.createContract.exists,
        })),
      });
      if (!r.ok) return setMsg({ tone: "error", text: r.message });
      const d = preview.debitLines;
      const e = preview.supplyEvents;
      setMsg({
        tone: "ok",
        text:
          `Đã nạp xong. Dòng báo nợ: ${formatNumber(d.new)} mới, ${formatNumber(d.changed)} thay đổi, ` +
          `${formatNumber(d.removed)} không còn trong file. Lần cấp: ${formatNumber(e.new)} mới, ` +
          `${formatNumber(e.changed)} thay đổi, ${formatNumber(e.removed)} không còn trong file. ` +
          `Lũy kế đầu kỳ đã cập nhật theo tracking.` +
          (Number(r.data.summary.contracts) > 0 ? ` Đã tạo ${formatNumber(Number(r.data.summary.contracts))} hợp đồng nguyên tắc.` : ""),
      });
      setPreview(null);
      router.refresh();
    });
  }

  function discard() {
    if (!preview) return;
    start(async () => {
      await discardTrackingImport(preview.importId);
      setPreview(null);
      setMsg({ tone: "warn", text: "Đã huỷ bản xem trước, chưa ghi gì vào dữ liệu." });
    });
  }

  const blocked = !!preview?.blockingErrors.length;
  const nothing =
    preview &&
    [preview.debitLines, preview.supplyEvents].every((c) => !c.new && !c.changed && !c.removed);

  return (
    <div className="flex flex-col gap-4">
      {!preview && (
        <Card>
          <TrackingDropzone busy={pending} onPayload={onPayload} />
        </Card>
      )}
      {msg && <Alert tone={msg.tone}>{msg.text}</Alert>}
      {preview && (
        <>
          <TrackingPreviewView preview={preview} />
          <MappingEditor
            key={preview.importId}
            preview={preview}
            suppliers={suppliers}
            materials={materials}
            busy={pending}
            fill={fill}
            onFill={(m, f) => setFill((s) => ({ ...s, [m]: f }))}
            makeContract={makeContract}
            onMakeContract={(m, on) => setMakeContract((s) => ({ ...s, [m]: on }))}
            onMapSuppliers={(items) => run(() => confirmSupplierMap({ importId: preview.importId, items }))}
            onMapMaterials={(items) => run(() => confirmMaterialMap({ importId: preview.importId, items }))}
          />
          <div className="sticky bottom-2 z-10 flex flex-wrap items-center gap-2 rounded-xl border border-[var(--line)] bg-[var(--surface)]/95 p-3 backdrop-blur">
            <Button variant="primary" icon="check" disabled={pending || blocked} onClick={apply}>
              {pending ? "Đang xử lý…" : nothing ? "Xác nhận (không có thay đổi)" : "Xác nhận nạp"}
            </Button>
            <Button icon="x" disabled={pending} onClick={discard}>
              Huỷ
            </Button>
            <p className="text-xs text-[var(--muted)]">
              Chưa có gì được ghi cho đến khi bấm Xác nhận. Bản xem trước hết hạn sau 24 giờ.
            </p>
          </div>
        </>
      )}
    </div>
  );
}
