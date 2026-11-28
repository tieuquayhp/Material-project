"use client";
import { useRef, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { importBaselines, type BaselineImport as Res } from "@/lib/actions/admin";
import { Icon } from "@/components/icons";
import { Alert, buttonCls } from "@/components/ui";
import { formatNumber } from "@/lib/format";

/** Chọn file JSON lũy kế (luy_ke_khoi_luong_vat_tu_theo_thau_phu_import) và nạp lại */
export function BaselineImport() {
  const ref = useRef<HTMLInputElement>(null);
  const router = useRouter();
  const [pending, start] = useTransition();
  const [msg, setMsg] = useState<{ tone: "ok" | "error"; text: string } | null>(null);

  function pick(file: File | undefined) {
    if (!file) return;
    setMsg(null);
    start(async () => {
      const r = await importBaselines(await file.text());
      if (ref.current) ref.current.value = "";
      if (!r.ok) return setMsg({ tone: "error", text: r.message });
      const d: Res = r.data;
      const parts = [
        `Đã nạp ${formatNumber(d.rows)} dòng lũy kế cho ${d.companies.join(", ")}`,
        `${formatNumber(d.matched)} dòng khớp danh mục vật tư`,
      ];
      if (d.unknown_companies.length)
        parts.push(`bỏ qua mã công ty lạ: ${d.unknown_companies.join(", ")}`);
      setMsg({ tone: "ok", text: parts.join("; ") + "." });
      router.refresh();
    });
  }

  return (
    <div className="flex flex-col gap-2">
      <label
        className={buttonCls(
          "primary",
          pending ? "pointer-events-none opacity-60" : "cursor-pointer",
        )}
      >
        <Icon name="upload" />
        {pending ? "Đang nạp…" : "Nạp file lũy kế (.json)"}
        <input
          ref={ref}
          type="file"
          accept=".json,application/json"
          className="sr-only"
          disabled={pending}
          onChange={(e) => pick(e.target.files?.[0])}
        />
      </label>
      {msg && <Alert tone={msg.tone}>{msg.text}</Alert>}
    </div>
  );
}
