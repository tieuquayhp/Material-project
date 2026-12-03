"use client";
import { useState } from "react";
import { Button } from "@/components/ui";

/** Sao chép bảng đang lọc dạng CSV (dán thẳng vào Excel) */
export function DocCopyCsv({ csv }: { csv: string }) {
  const [msg, setMsg] = useState("Sao chép CSV");
  return (
    <Button
      type="button"
      icon="copy"
      onClick={async () => {
        try {
          await navigator.clipboard.writeText(csv);
          setMsg("Đã sao chép");
        } catch {
          setMsg("Không sao chép được");
        }
        setTimeout(() => setMsg("Sao chép CSV"), 1800);
      }}
    >
      {msg}
    </Button>
  );
}
