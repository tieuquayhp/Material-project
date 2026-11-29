"use client";
import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { signIn } from "@/lib/supabase/client";
import { vi } from "@/lib/i18n/vi";
import { LOGIN_MESSAGES } from "@/lib/db/login-messages";
import { Icon } from "@/components/icons";
import { Alert, Button, Field, inputCls } from "@/components/ui";

export default function LoginPage() {
  const router = useRouter();
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  // lỗi trả về khi form được gửi trực tiếp (trước khi JS tải xong)
  useEffect(() => {
    const code = new URLSearchParams(window.location.search).get("loi");
    if (code) setError(LOGIN_MESSAGES[code] ?? LOGIN_MESSAGES.INVALID);
  }, []);

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError("");
    const error = await signIn(email, password);
    setBusy(false);
    if (error) return setError(error);
    router.replace("/tong-quan");
    router.refresh();
  }

  return (
    <main className="mx-auto flex min-h-dvh max-w-sm flex-col justify-center gap-6 px-4 py-10">
      <div className="flex flex-col items-start gap-3">
        <span className="grid size-11 place-items-center rounded-xl bg-[var(--accent)] text-[var(--on-accent)]">
          <Icon name="file" className="size-5" />
        </span>
        <div>
          <h1 className="text-2xl font-bold tracking-tight">{vi.app.name}</h1>
          <p className="text-sm text-[var(--muted)]">{vi.app.project}</p>
        </div>
      </div>
      <form
        method="post"
        action="/api/auth/login"
        onSubmit={submit}
        className="flex flex-col gap-4 rounded-xl border border-[var(--line)] bg-[var(--surface)] p-5 shadow-sm"
      >
        <Field label="Email">
          <input
            className={inputCls}
            type="email"
            name="email"
            autoComplete="username"
            inputMode="email"
            autoCapitalize="none"
            required
            value={email}
            onChange={(e) => setEmail(e.target.value)}
          />
        </Field>
        <Field label="Mật khẩu">
          <input
            className={inputCls}
            type="password"
            name="password"
            autoComplete="current-password"
            required
            value={password}
            onChange={(e) => setPassword(e.target.value)}
          />
        </Field>
        {error && <Alert>{error}</Alert>}
        <Button type="submit" variant="primary" disabled={busy} aria-busy={busy} className="w-full">
          {busy ? "Đang đăng nhập…" : "Đăng nhập"}
        </Button>
      </form>
      <p className="text-center text-xs text-[var(--muted)]">
        Quên mật khẩu? Liên hệ quản trị để được cấp lại.
      </p>
    </main>
  );
}
