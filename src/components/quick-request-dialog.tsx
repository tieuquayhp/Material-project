"use client";
import { useState } from "react";
import { useRouter } from "next/navigation";
import { quickAddRequest } from "@/lib/actions/quick-request";
import { Alert, Button, inputCls } from "@/components/ui";

type Opt = { id: string; name: string };

/** Thêm phiếu nhanh: số phiếu, ngày, công ty, hạng mục, vật tư, ngày dự kiến/giao; xong mở phiếu để đính kèm file PDF */
export function QuickRequestDialog({ companies, workItems }: { companies: Opt[]; workItems: Opt[] }) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState("");
  const today = new Date().toISOString().slice(0, 10);

  async function submit(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const fd = new FormData(e.currentTarget);
    setBusy(true);
    setErr("");
    const r = await quickAddRequest(Object.fromEntries(fd));
    setBusy(false);
    if (!r.ok) return setErr(r.message ?? "Không lưu được");
    setOpen(false);
    router.push(`/phieu/${r.data.id}`);
  }

  return (
    <>
      <Button type="button" icon="plus" onClick={() => setOpen(true)}>
        Thêm nhanh
      </Button>
      {open && (
        <div role="dialog" aria-modal="true" aria-label="Thêm phiếu nhanh" className="fixed inset-0 z-50 flex items-start justify-center overflow-y-auto bg-black/60 p-3 sm:p-6" onClick={() => !busy && setOpen(false)}>
          <form onSubmit={submit} onClick={(e) => e.stopPropagation()} className="flex w-full max-w-lg flex-col gap-3 rounded-xl bg-[var(--surface)] p-4 shadow-xl">
            <h2 className="text-base font-semibold">Thêm phiếu đề nghị nhanh</h2>
            <p className="text-xs text-[var(--muted)]">Ghi nhận phiếu đã có, không qua luồng duyệt. Có ngày giao thì phiếu ở trạng thái Đã giao đủ, chưa có thì Đã duyệt. Sau khi lưu có thể đính kèm file PDF phiếu.</p>
            <div className="grid grid-cols-2 gap-3">
              <label className="flex flex-col gap-1.5 text-[13px] font-medium text-[var(--muted)]">
                Số phiếu *
                <input name="requestNo" required placeholder="vd: 128/TV" className={inputCls} autoFocus />
              </label>
              <label className="flex flex-col gap-1.5 text-[13px] font-medium text-[var(--muted)]">
                Ngày đề nghị *
                <input name="requestDate" type="date" required defaultValue={today} className={inputCls} />
              </label>
            </div>
            <div className="grid grid-cols-2 gap-3">
              <label className="flex flex-col gap-1.5 text-[13px] font-medium text-[var(--muted)]">
                Công ty *
                <select name="companyId" required className={inputCls} defaultValue={companies.length === 1 ? companies[0].id : ""}>
                  <option value="">— Chọn —</option>
                  {companies.map((c) => (
                    <option key={c.id} value={c.id}>
                      {c.name}
                    </option>
                  ))}
                </select>
              </label>
              <label className="flex flex-col gap-1.5 text-[13px] font-medium text-[var(--muted)]">
                Hạng mục
                <select name="workItemId" className={inputCls}>
                  <option value="">— Không chọn —</option>
                  {workItems.map((w) => (
                    <option key={w.id} value={w.id}>
                      {w.name}
                    </option>
                  ))}
                </select>
              </label>
            </div>
            <label className="flex flex-col gap-1.5 text-[13px] font-medium text-[var(--muted)]">
              Vật tư đề nghị
              <textarea name="materials" rows={2} maxLength={2000} className={inputCls} />
            </label>
            <div className="grid grid-cols-2 gap-3">
              <label className="flex flex-col gap-1.5 text-[13px] font-medium text-[var(--muted)]">
                Ngày dự kiến
                <input name="expectedDate" type="date" className={inputCls} />
              </label>
              <label className="flex flex-col gap-1.5 text-[13px] font-medium text-[var(--muted)]">
                Ngày giao hàng
                <input name="deliveredDate" type="date" className={inputCls} />
              </label>
            </div>
            {err && <Alert>{err}</Alert>}
            <div className="flex justify-end gap-2">
              <Button type="button" onClick={() => setOpen(false)} disabled={busy}>
                Huỷ
              </Button>
              <Button type="submit" variant="primary" disabled={busy}>
                {busy ? "Đang lưu…" : "Thêm phiếu"}
              </Button>
            </div>
          </form>
        </div>
      )}
    </>
  );
}
