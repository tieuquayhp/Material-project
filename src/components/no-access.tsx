import { Alert } from "@/components/ui";

/** Hiện khi người dùng chưa được cấp quyền xem một mục (xem Quản trị > Phân quyền) */
export function NoAccess({ what = "mục này" }: { what?: string }) {
  return <Alert>Bạn chưa được cấp quyền xem {what}. Hãy liên hệ quản trị để được phân quyền.</Alert>;
}
