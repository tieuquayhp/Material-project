import { supabaseServer } from "@/lib/supabase/server";

/** Người ghi được sổ văn bản: đơn vị BĐH / Bộ phận vật tư hoặc Quản trị (hàm DB can_write_docs là nguồn quyết định) */
export async function canWriteDocs(): Promise<boolean> {
  const sb = await supabaseServer();
  const { data } = await sb.rpc("can_write_docs");
  return data === true;
}
