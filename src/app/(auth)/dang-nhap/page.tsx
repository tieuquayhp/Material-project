"use client";
import { useState } from "react";
import { useRouter } from "next/navigation";
import { supabaseBrowser } from "@/lib/supabase/client";
import { vi } from "@/lib/i18n/vi";
import { Icon } from "@/components/icons";
import { Alert, Button, Field, inputCls } from "@/components/ui";

export default function LoginPage() {
  const router = useRouter();
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError("");
    const { error } = await supabaseBrowser().auth.signInWithPassword({ email, password });
    setBusy(false);
    if (error) return setError("Sai email hoặc mật khẩu");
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
