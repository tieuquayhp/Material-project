// Khung chờ trong lúc tải dữ liệu trang, tránh màn hình trắng và nhảy bố cục
export default function Loading() {
  return (
    <div className="flex animate-pulse flex-col gap-4" aria-busy="true" aria-live="polite">
      <span className="sr-only">Đang tải…</span>
      <div className="h-8 w-48 rounded-lg bg-[var(--line)]" />
      <div className="h-24 rounded-xl border border-[var(--line)] bg-[var(--surface)]" />
      <div className="flex flex-col divide-y divide-[var(--line)] rounded-xl border border-[var(--line)] bg-[var(--surface)]">
        {Array.from({ length: 6 }, (_, i) => (
          <div key={i} className="flex items-center justify-between gap-3 px-4 py-4">
            <div className="flex flex-1 flex-col gap-2">
              <div className="h-4 w-40 rounded bg-[var(--line)]" />
              <div className="h-3 w-2/3 rounded bg-[var(--surface-2)]" />
            </div>
            <div className="h-6 w-20 rounded-full bg-[var(--surface-2)]" />
          </div>
        ))}
      </div>
    </div>
  );
}
