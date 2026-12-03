"use client";
import { useEffect, useRef, useState } from "react";
import { Icon } from "@/components/icons";
import { cx, inputCls } from "@/components/ui";

/** Trang có thể bị dựng lại khi địa chỉ đổi: giữ danh sách đang mở trong vài giây sau lần tick gần nhất */
let keepOpenUntil = 0;
const KEY = "ncc-open-until";
/** Ghi cả vào sessionStorage: nếu trang bị tải lại hẳn (chuyển trang dự phòng) danh sách vẫn mở */
function holdOpen() {
  keepOpenUntil = Date.now() + 5000;
  try {
    sessionStorage.setItem(KEY, String(keepOpenUntil));
  } catch {}
}
function shouldBeOpen() {
  let until = keepOpenUntil;
  try {
    until = Math.max(until, Number(sessionStorage.getItem(KEY) ?? 0));
  } catch {}
  return Date.now() < until;
}

const fold = (s: string) => s.normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/[đĐ]/g, "d").toLowerCase();

/** Chọn nhiều nhà cung cấp bằng hộp kiểm (name="ncc" lặp lại → ?ncc=a&ncc=b). Nằm trong LiveSearchForm
 *  nên tick/bỏ tick là danh sách tự lọc lại. Ô tìm trong danh sách không có name nên không vào địa chỉ. */
export function SupplierMultiSelect({ suppliers, value }: { suppliers: { id: string; name: string }[]; value: string[] }) {
  const [sel, setSel] = useState<string[]>(value);
  const [open, setOpen] = useState(false);
  const [filter, setFilter] = useState("");
  const box = useRef<HTMLDivElement>(null);
  const lastProp = useRef(value.join(","));

  // Mở lại sau khi trang dựng lại (sau hydrate để không lệch SSR)
  useEffect(() => {
    if (shouldBeOpen()) setOpen(true);
  }, []);

  // Địa chỉ đổi từ bên ngoài ("Xoá lọc", Back…): đồng bộ lại các hộp kiểm
  useEffect(() => {
    const k = value.join(",");
    if (k !== lastProp.current) {
      lastProp.current = k;
      setSel(value);
    }
  }, [value]);

  useEffect(() => {
    if (!open) return;
    const close = (e: MouseEvent) => {
      if (box.current && !box.current.contains(e.target as Node)) setOpen(false);
    };
    const esc = (e: KeyboardEvent) => e.key === "Escape" && setOpen(false);
    document.addEventListener("mousedown", close);
    document.addEventListener("keydown", esc);
    return () => {
      document.removeEventListener("mousedown", close);
      document.removeEventListener("keydown", esc);
    };
  }, [open]);

  const f = fold(filter.trim());
  const names = new Map(suppliers.map((s) => [s.id, s.name]));
  const label =
    sel.length === 0 ? "Mọi nhà cung cấp" : sel.length === 1 ? (names.get(sel[0]) ?? "1 nhà cung cấp") : `${sel.length} nhà cung cấp`;

  return (
    <div ref={box} className="relative min-w-0">
      <button
        type="button"
        onClick={() => setOpen((o) => !o)}
        aria-expanded={open}
        aria-label="Nhà cung cấp"
        className={cx(inputCls, "flex items-center justify-between gap-2 text-left", sel.length > 0 && "border-[var(--accent)]")}
      >
        <span className="truncate">{label}</span>
        <Icon name={open ? "up" : "down"} className="size-4 shrink-0" />
      </button>
      {/* Luôn render hộp kiểm (ẩn bằng CSS) để giá trị đã chọn vẫn nằm trong form khi đóng danh sách */}
      <div
        className={cx(
          "absolute left-0 top-full z-30 mt-1 w-full min-w-64 rounded-lg border border-[var(--line)] bg-[var(--surface)] p-2 shadow-lg",
          !open && "hidden",
        )}
      >
        <div className="mb-2 flex items-center gap-2">
          <input
            type="search"
            value={filter}
            onChange={(e) => setFilter(e.target.value)}
            onKeyDown={(e) => e.key === "Enter" && e.preventDefault()}
            placeholder="Tìm nhà cung cấp…"
            aria-label="Tìm trong danh sách nhà cung cấp"
            className={inputCls}
          />
          {sel.length > 0 && (
            <button type="button" onClick={() => {
                holdOpen();
                setSel([]);
                // Bỏ chọn không phát sự kiện input: báo cho LiveSearchForm biết để lọc lại
                setTimeout(() => box.current?.querySelector("input[type=checkbox]")?.dispatchEvent(new Event("input", { bubbles: true })), 0);
              }} className="shrink-0 text-sm font-semibold text-[var(--link)]">
              Bỏ chọn
            </button>
          )}
        </div>
        <ul className="max-h-64 overflow-y-auto">
          {suppliers.map((s) => (
            <li key={s.id} className={cx(f && !fold(s.name).includes(f) && !sel.includes(s.id) && "hidden")}>
              <label className="flex min-h-9 cursor-pointer items-start gap-2 rounded px-1 py-1.5 text-sm hover:bg-[var(--surface-2)]">
                <input
                  type="checkbox"
                  name="ncc"
                  value={s.id}
                  checked={sel.includes(s.id)}
                  onChange={(e) => {
                    holdOpen();
                    setSel((cur) => (e.target.checked ? [...cur, s.id] : cur.filter((x) => x !== s.id)));
                  }}
                  className="mt-0.5 size-4 shrink-0"
                />
                <span>{s.name}</span>
              </label>
            </li>
          ))}
        </ul>
      </div>
    </div>
  );
}
