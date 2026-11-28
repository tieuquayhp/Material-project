"use client";
import { useState } from "react";
import { inputCls } from "@/components/ui";

/** Ô mật khẩu có nút tạo mật khẩu ngẫu nhiên (hiện rõ để báo lại cho người dùng) */
export function PasswordInput({ required }: { required?: boolean }) {
  const [v, setV] = useState("");
  const gen = () => {
    const chars = "abcdefghjkmnpqrstuvwxyzABCDEFGHJKMNPQRSTUVWXYZ23456789";
    const a = new Uint32Array(10);
    crypto.getRandomValues(a);
    setV(Array.from(a, (n) => chars[n % chars.length]).join(""));
  };
  return (
    <span className="flex gap-2">
      <input
        name="password"
        type="text"
        required={required}
        minLength={8}
        value={v}
        onChange={(e) => setV(e.target.value)}
        className={inputCls}
        autoComplete="new-password"
      />
      <button
        type="button"
        onClick={gen}
        className="shrink-0 rounded-lg border border-[var(--line)] px-3 text-sm font-semibold text-[var(--link)] hover:bg-[var(--surface-2)]"
      >
        Tạo ngẫu nhiên
      </button>
    </span>
  );
}
