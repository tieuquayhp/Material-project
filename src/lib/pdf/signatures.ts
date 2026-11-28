// Khối chữ ký trên phiếu (dùng cả ở PDF và trang quản trị quy trình; không import module Node).
/** Khối ký: key = approval_steps.signature_key ("requester" = người lập phiếu). */
export const SIGNATURE_ROWS: { group?: string; slots: { key: string; title: string }[] }[][] = [
  [
    { group: "XÁC NHẬN CỦA BAN ĐHDA NHIỆT ĐIỆN LONG PHÚ 1", slots: [{ key: "bdh_vat_tu", title: "BĐH / BỘ PHẬN VẬT TƯ" }] },
    { group: "ĐƠN VỊ ĐỀ NGHỊ", slots: [{ key: "chi_huy_truong", title: "CHỈ HUY TRƯỞNG" }, { key: "requester", title: "NGƯỜI ĐỀ NGHỊ" }] },
  ],
  [
    {
      slots: [
        { key: "ptgd", title: "PHÓ TỔNG GIÁM ĐỐC PHỤ TRÁCH" },
        { key: "xay_lap", title: "Ý KIẾN PHÒNG XÂY LẮP TCT" },
        { key: "kinh_doanh", title: "PHÒNG KINH DOANH TCT" },
      ],
    },
  ],
];

/** Nhãn ô ký cho trang quản trị quy trình. */
export const SIGNATURE_LABELS: Record<string, string> = Object.fromEntries(
  SIGNATURE_ROWS.flat().flatMap((g) => g.slots).filter((s) => s.key !== "requester").map((s) => [s.key, s.title]),
);

