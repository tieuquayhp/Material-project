import { redirect } from "next/navigation";
import { getMe } from "@/lib/data";
import { firstAdminTab } from "./admin-guard";

export default async function AdminIndex() {
  redirect(firstAdminTab(await getMe()) ?? "/tong-quan");
}
