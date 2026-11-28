"use client";
import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { setUserActive } from "@/lib/actions/users";
import { Alert, Button } from "@/components/ui";

/** Khoá / mở khoá tài khoản (khoá thì người dùng không đăng nhập được nữa) */
export function UserLockButton({ id, active }: { id: string; active: boolean }) {
  const router = useRouter();
  const [err, setErr] = useState("");
  const [pending, start] = useTransition();
  return (
    <span className="flex flex-col items-end gap-2">
      <Button
        type="button"
        variant={active ? "danger" : "primary"}
        icon={active ? "ban" : "check"}
        disabled={pending}
        onClick={() =>
          start(async () => {
            const r = await setUserActive(id, !active);
            if (!r.ok) return setErr(r.message);
            setErr("");
            router.refresh();
          })
        }
      >
        {pending ? "Đang lưu…" : active ? "Khoá tài khoản" : "Mở khoá"}
      </Button>
      {err && <Alert>{err}</Alert>}
    </span>
  );
}
