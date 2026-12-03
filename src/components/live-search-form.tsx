"use client";
import { useEffect, useRef, useTransition, type ComponentProps } from "react";
import { usePathname, useRouter, useSearchParams } from "next/navigation";

const DEBOUNCE_MS = 300;

/** Next có thể dựng lại nội dung trang khi địa chỉ đổi (ô tìm mất con trỏ). Nhớ ở mức module để trả con trỏ lại sau khi dựng lại. */
let refocusUntil = 0;

/** Form lọc GET nhưng tìm ngay khi gõ: ô tìm kiếm (name="q") đổi thì sau 0,3 giây tự cập nhật địa chỉ trang
 *  (giữ nguyên các bộ lọc khác, về trang 1) và danh sách tải lại, không cần bấm "Lọc".
 *  - Gõ tiếng Việt kiểu Telex/VNI: không tìm khi đang ghép dấu (composition), tránh tìm giữa chừng.
 *  - Nhấn Enter hoặc nút "Lọc" vẫn chạy như cũ. Con trỏ giữ nguyên vì ô nhập không bị dựng lại.
 *  - Khi đang tải, nội dung trang mờ nhẹ (thuộc tính data-searching trên <body>, xem globals.css). */
export function LiveSearchForm(props: ComponentProps<"form">) {
  const router = useRouter();
  const pathname = usePathname();
  const params = useSearchParams();
  const [pending, startTransition] = useTransition();
  const formRef = useRef<HTMLFormElement>(null);
  const timer = useRef<ReturnType<typeof setTimeout>>(undefined);
  const composing = useRef(false);
  const guard = useRef<ReturnType<typeof setTimeout>>(undefined);

  useEffect(() => {
    document.body.toggleAttribute("data-searching", pending);
    return () => document.body.removeAttribute("data-searching");
  }, [pending]);

  // "Xoá lọc", nút Back… đổi địa chỉ từ bên ngoài: đồng bộ lại ô tìm kiếm nếu người dùng không đang gõ
  const mounted = useRef(false);
  useEffect(() => {
    const input = formRef.current?.querySelector<HTMLInputElement>('input[name="q"]');
    if (!input) return;
    if (!mounted.current && Date.now() < refocusUntil && document.activeElement !== input) {
      input.focus();
      input.setSelectionRange(input.value.length, input.value.length);
    }
    if (!mounted.current) {
      // Lần đầu (vừa hydrate): chữ đã gõ trước khi trang sẵn sàng chưa phát sự kiện input → áp dụng ngay, đừng ghi đè
      mounted.current = true;
      if (input.value !== (params.get("q") ?? "")) schedule();
      return;
    }
    if (document.activeElement !== input) input.value = params.get("q") ?? "";
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [params]);

  useEffect(
    () => () => {
      clearTimeout(timer.current);
      clearTimeout(guard.current);
    },
    [],
  );

  function go() {
    const form = formRef.current;
    if (!form) return;
    const next = new URLSearchParams();
    new FormData(form).forEach((v, k) => {
      if (typeof v === "string" && v.trim() !== "") next.append(k, v);
    });
    const qs = next.toString();
    if (qs === params.toString()) return;
    if (document.activeElement && formRef.current?.contains(document.activeElement) && (document.activeElement as HTMLInputElement).name === "q") {
      refocusUntil = Date.now() + 5000;
    }
    const target = qs ? `${pathname}?${qs}` : pathname;
    startTransition(() => router.replace(target, { scroll: false }));
    // Dự phòng: nếu chuyển trang mềm bị treo (RSC bị huỷ/không về), sau 3 giây chuyển trang thường để không bao giờ "tìm không ra phản hồi"
    clearTimeout(guard.current);
    guard.current = setTimeout(() => {
      if (window.location.pathname + window.location.search !== target) window.location.assign(target);
    }, 3000);
  }

  function schedule() {
    clearTimeout(timer.current);
    clearTimeout(guard.current); // người dùng còn đang gõ: bỏ dự phòng cũ, go() sau đó sẽ đặt lại
    timer.current = setTimeout(go, DEBOUNCE_MS);
  }

  return (
    <form
      {...props}
      ref={formRef}
      onInput={(e) => {
        props.onInput?.(e);
        const t = e.target as HTMLInputElement;
        if ((t.name === "q" && !composing.current) || (t.type === "checkbox" && t.name)) schedule();
      }}
      onCompositionStart={(e) => {
        props.onCompositionStart?.(e);
        composing.current = true;
      }}
      onCompositionEnd={(e) => {
        props.onCompositionEnd?.(e);
        composing.current = false;
        if ((e.target as HTMLInputElement).name === "q") schedule();
      }}
      onSubmit={(e) => {
        props.onSubmit?.(e);
        if (e.defaultPrevented) return;
        e.preventDefault(); // Enter / nút Lọc: áp ngay, không đợi
        clearTimeout(timer.current);
        go();
      }}
    />
  );
}
