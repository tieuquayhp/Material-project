import { describe, expect, it, vi } from "vitest";
import { kindLabel, NOTIFICATION_KINDS, safeLink, timeAgo } from "@/lib/notifications";

describe("thông báo", () => {
  it("chỉ mở đường dẫn trong app", () => {
    expect(safeLink("/hop-dong/abc")).toBe("/hop-dong/abc");
    expect(safeLink("https://ngoai.example")).toBe("/thong-bao");
    expect(safeLink("//ngoai.example")).toBe("/thong-bao");
    expect(safeLink(null)).toBe("/thong-bao");
  });

  it("thời gian tương đối", () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date("2026-11-29T10:00:00Z"));
    expect(timeAgo("2026-11-29T09:59:30Z")).toBe("vừa xong");
    expect(timeAgo("2026-11-29T09:15:00Z")).toBe("45 phút trước");
    expect(timeAgo("2026-11-29T07:00:00Z")).toBe("3 giờ trước");
    expect(timeAgo("2026-11-27T10:00:00Z")).toBe("2 ngày trước");
    vi.useRealTimers();
  });

  it("tên loại thông báo, đủ 6 loại khớp ràng buộc trong DB", () => {
    expect(kindLabel("over_contract")).toBe("Vượt khối lượng hợp đồng");
    expect(kindLabel("loai_la")).toBe("Thông báo");
    expect(NOTIFICATION_KINDS.map((k) => k.kind).sort()).toEqual([
      "contract_expiring",
      "outside_contract",
      "over_contract",
      "pending_approval",
      "returned",
      "tracking_import",
    ]);
  });
});
