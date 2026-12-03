"use client";
import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { setRequestNumber } from "@/lib/actions/requests";
import { vi } from "@/lib/i18n/vi";
import { Alert, Button, Card, Field, SectionTitle, inputCls } from "@/components/ui";

/** Khối "Vào số và ngày" — chỉ hiện cho người có quyền requests.number, khi phiếu đã duyệt xong */
export function RequestNumberBox(p: { id: string; currentNo: string | null; currentSeq: string; currentDate: string; suffix: string }) {
  const router = useRouter();
  const [no, setNo] = useState(p.currentSeq);
  const [date, setDate] = useState(p.currentDate);
  const [msg, setMsg] = useState<{ tone: "error" | "ok"; text: string } | null>(null);
  const [pending, start] = useTransition();
  const save = () =>
    start(async () => {
      const res = await setRequestNumber(p.id, no, date);
      if (res.ok) {
        setMsg({ tone: "ok", text: "Đã ghi số và ngày phiếu" });
        router.refresh();
      } else setMsg({ tone: "error", text: res.message ?? vi.errors[res.code as keyof typeof vi.errors] ?? vi.errors.UNKNOWN });
    });
  return (
    <Card>
      <SectionTitle>{p.currentNo ? "Sửa số và ngày phiếu" : "Vào số và ngày phiếu"}</SectionTitle>
      <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
        <Field label="Số phiếu *" hint={p.suffix ? `Hậu tố ${p.suffix} tự thêm. VD: 12 hoặc 12A` : "VD: 12 hoặc 12A"}>
          <input
            className={inputCls}
            name="request_no"
            maxLength={9}
            inputMode="text"
            value={no}
            onChange={(e) => setNo(e.target.value)}
          />
        </Field>
        <Field label="Ngày phiếu *">
          <input className={inputCls} name="request_date" type="date" value={date} onChange={(e) => setDate(e.target.value)} />
        </Field>
      </div>
      {msg && <Alert tone={msg.tone === "ok" ? "ok" : "error"}>{msg.text}</Alert>}
      <div className="mt-3">
        <Button variant="primary" icon="check" disabled={pending || !no.trim() || !date} onClick={save}>
          Ghi số và ngày
        </Button>
      </div>
    </Card>
  );
}
