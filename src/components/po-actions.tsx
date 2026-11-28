"use client";
import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import {
  cancelPurchaseOrder,
  deletePurchaseOrder,
  receivePurchaseOrder,
  reopenPurchaseOrder,
} from "@/lib/actions/purchase-orders";
import { ConfirmDelete } from "@/components/confirm-delete";
import { formatNumber } from "@/lib/format";
import { Alert, Button, Card, Field, LinkButton, SectionTitle, inputCls } from "@/components/ui";

type Line = {
  id: string;
  lineNo: number;
  name: string;
  unit: string;
  qtyOrdered: number;
  qtyReceived: number;
};
export type PrintDefaults = {
  dot: string;
  hd: string;
  loai: string;
  tg: string;
  dd: string;
  nn: string;
  sdt: string;
};

const PRINT_FIELDS: [keyof PrintDefaults, string, string?][] = [
  ["dot", "Đơn đặt hàng đợt"],
  ["hd", "Số hợp đồng nguyên tắc", "vd: 1304/2026 /HĐNT/ PV-BD"],
  ["loai", "Nội dung đặt hàng (sau “đặt hàng”)", "vd: vật tư sika xây dựng"],
  ["tg", "Thời gian giao hàng"],
  ["dd", "Địa điểm giao hàng"],
  ["nn", "Người nhận hàng"],
  ["sdt", "Số điện thoại"],
];

export function PoActions(p: {
  id: string;
  poNo: string;
  canWrite: boolean;
  cancelled: boolean;
  /** đã nhận hàng thì không xoá được, chỉ huỷ */
  hasReceipts: boolean;
  lines: Line[];
  print: PrintDefaults;
}) {
  const router = useRouter();
  const [mode, setMode] = useState<"receive" | "cancel" | "print" | null>(null);
  const [msg, setMsg] = useState<{ tone: "error" | "ok"; text: string } | null>(null);
  const [pending, start] = useTransition();
  const [recv, setRecv] = useState<Record<string, string>>(() =>
    Object.fromEntries(p.lines.map((l) => [l.id, String(l.qtyReceived)])),
  );
  const [print, setPrint] = useState<PrintDefaults>(p.print);

  const done = (text: string) => {
    setMsg({ tone: "ok", text });
    setMode(null);
    router.refresh();
  };

  function saveReceive() {
    const lines = p.lines.map((l) => ({ id: l.id, qtyReceived: Number(recv[l.id] || 0) }));
    if (lines.some((l) => !(l.qtyReceived >= 0)))
      return setMsg({ tone: "error", text: "Số đã nhận phải là số không âm" });
    start(async () => {
      const res = await receivePurchaseOrder(p.id, lines);
      if (res.ok) done("Đã lưu số lượng đã nhận");
      else setMsg({ tone: "error", text: res.message });
    });
  }
  function cancel() {
    start(async () => {
      const res = await cancelPurchaseOrder(p.id);
      if (res.ok) done(`Đã huỷ đơn ${p.poNo}`);
      else setMsg({ tone: "error", text: res.message });
    });
  }
  function reopen() {
    start(async () => {
      const res = await reopenPurchaseOrder(p.id);
      if (res.ok) done(`Đã mở lại đơn ${p.poNo}`);
      else setMsg({ tone: "error", text: res.message });
    });
  }
  async function download() {
    setMsg(null);
    start(async () => {
      // route vừa lưu thông tin in (để lần sau tự điền) vừa trả file Excel
      const res = await fetch(`/api/don-dat-hang/${p.id}/xlsx`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(print),
      });
      if (!res.ok) {
        const j = await res.json().catch(() => null);
        return setMsg({ tone: "error", text: j?.message ?? "Không tạo được file Excel" });
      }
      const blob = await res.blob();
      const name =
        decodeURIComponent(
          res.headers.get("Content-Disposition")?.match(/filename\*=UTF-8''([^;]+)/)?.[1] ?? "",
        ) || `Don dat hang ${p.poNo}.xlsx`;
      const a = document.createElement("a");
      a.href = URL.createObjectURL(blob);
      a.download = name;
      a.click();
      setTimeout(() => URL.revokeObjectURL(a.href), 1000);
      setMode(null);
      router.refresh();
    });
  }

  return (
    <div className="flex flex-col gap-3">
      <div className="flex flex-wrap gap-2">
        <Button
          variant="primary"
          icon="download"
          onClick={() => setMode(mode === "print" ? null : "print")}
        >
          Tải đơn đặt hàng
        </Button>
        {p.canWrite && !p.cancelled && (
          <>
            <Button icon="inbox" onClick={() => setMode(mode === "receive" ? null : "receive")}>
              Nhận hàng
            </Button>
            <LinkButton href={`/don-dat-hang/${p.id}/sua`} icon="pencil">
              Sửa
            </LinkButton>
            <Button
              variant="danger"
              icon="ban"
              onClick={() => setMode(mode === "cancel" ? null : "cancel")}
            >
              Huỷ đơn
            </Button>
          </>
        )}
        {p.canWrite && p.cancelled && (
          <Button icon="undo" disabled={pending} onClick={reopen}>
            Mở lại đơn
          </Button>
        )}
        {p.canWrite && (
          <LinkButton href={`/don-dat-hang/moi?copy=${p.id}`} icon="plus">
            Sao chép
          </LinkButton>
        )}
        {p.canWrite && (p.cancelled || !p.hasReceipts) && (
          <ConfirmDelete
            action={deletePurchaseOrder.bind(null, p.id)}
            label="Xoá đơn"
            confirm={`Xoá hẳn đơn ${p.poNo}? Thao tác này không hoàn tác được. Nếu chỉ muốn ngừng đơn mà vẫn lưu vết, hãy chọn Huỷ đơn.`}
            redirectTo="/don-dat-hang"
          />
        )}
      </div>
      {msg && <Alert tone={msg.tone}>{msg.text}</Alert>}

      {mode === "print" && (
        <Card>
          <SectionTitle>Thông tin in trên đơn</SectionTitle>
          <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
            {PRINT_FIELDS.map(([k, label, ph]) => (
              <Field
                key={k}
                label={label}
                className={k === "loai" || k === "dd" ? "sm:col-span-2" : undefined}
              >
                <input
                  value={print[k]}
                  placeholder={ph}
                  onChange={(e) => setPrint((s) => ({ ...s, [k]: e.target.value }))}
                  className={inputCls}
                />
              </Field>
            ))}
          </div>
          <p className="mt-2 text-xs text-[var(--muted)]">
            Thông tin được lưu cho đơn này; số hợp đồng tự điền cho các đơn sau của cùng NCC. Ghi
            chú từng dòng vật tư lấy từ cột Ghi chú của dòng.
          </p>
          <div className="mt-3 flex gap-2">
            <Button variant="primary" icon="download" disabled={pending} onClick={download}>
              {pending ? "Đang tạo file…" : "Tải file Excel"}
            </Button>
            <Button onClick={() => setMode(null)}>Đóng</Button>
          </div>
        </Card>
      )}

      {mode === "receive" && (
        <Card>
          <SectionTitle aside="Nhập tổng số đã nhận đến nay">Nhận hàng</SectionTitle>
          <ul className="flex flex-col gap-2">
            {p.lines.map((l) => (
              <li key={l.id} className="grid grid-cols-[1fr_8rem] items-center gap-2 text-sm">
                <span className="min-w-0">
                  {l.lineNo}. {l.name}{" "}
                  <span className="num text-[var(--muted)]">
                    (đặt {formatNumber(l.qtyOrdered)} {l.unit})
                  </span>
                </span>
                <input
                  inputMode="decimal"
                  aria-label={`Đã nhận ${l.name}`}
                  value={recv[l.id]}
                  onChange={(e) =>
                    setRecv((s) => ({ ...s, [l.id]: e.target.value.replace(",", ".") }))
                  }
                  className={`${inputCls} num text-right`}
                />
              </li>
            ))}
          </ul>
          <div className="mt-3 flex flex-wrap gap-2">
            <Button variant="primary" icon="check" disabled={pending} onClick={saveReceive}>
              Lưu số đã nhận
            </Button>
            <Button
              onClick={() =>
                setRecv(Object.fromEntries(p.lines.map((l) => [l.id, String(l.qtyOrdered)])))
              }
            >
              Nhận đủ tất cả
            </Button>
            <Button onClick={() => setMode(null)}>Đóng</Button>
          </div>
        </Card>
      )}

      {mode === "cancel" && (
        <Alert tone="warn">
          <span className="block">
            Huỷ đơn {p.poNo}? Đơn huỷ vẫn được lưu để tra cứu nhưng không tính vào số đã đặt của
            phiếu.
          </span>
          <span className="mt-2 flex gap-2">
            <Button variant="danger" icon="ban" disabled={pending} onClick={cancel}>
              Xác nhận huỷ
            </Button>
            <Button onClick={() => setMode(null)}>Không huỷ</Button>
          </span>
        </Alert>
      )}
    </div>
  );
}
