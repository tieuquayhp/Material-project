# Contract: Nạp tracking

## 1. File nguồn được nhận

Tải lên một `.zip` (nén thư mục `Du lieu luy ke` hoặc thư mục cha `Long Phu`) **hoặc** chọn nhiều file.
Chỉ xét file trong thư mục `Du lieu luy ke/` (nếu có thư mục này trong file nén) hoặc ở gốc.

| Loại | Mẫu tên (regex, không phân biệt hoa thường) | Bắt buộc |
|------|---------------------------------------------|----------|
| `bao_no_TV` / `bao_no_VD` / `bao_no_MT` | `^tracking_bao_no_(TV\|VD\|MT)(_v(\d+))?\.csv$` | ít nhất 1 |
| `lan_cap` | `^tracking_lan_cap_hang_thau_phu(_v(\d+))?\.csv$` | không |
| `ncc_info` | `^ncc_info_(.+?)(_v(\d+))?\.json$` → mã NCC = nhóm 1 | không |
| `danh_muc` | `^danh_muc_vat_tu_(.+?)(_v(\d+))?\.json$` | không |
| `ncc_index` | `^NCC_INDEX\.json$` | không |

Bỏ qua: tên chứa `.bak_`, thư mục `_luu_tru`, `_to_delete`, `rebuild_*`, mọi file khác.
Mỗi loại (và mỗi mã NCC với `ncc_info`/`danh_muc`) chọn phiên bản lớn nhất; không hậu tố = 1.

### Cột CSV (dòng đầu là tiêu đề, UTF-8 có thể có BOM)

`tracking_bao_no_*`: `so_dot`(int, bắt buộc), `ma_ncc`(bắt buộc), `ten_ncc`, `ten_vat_tu`(bắt buộc),
`ngay_lap_ho_so`(dd/mm/yyyy | yyyy-mm-dd | trống), `khoiluong_ky_nay`, `khoiluong_luy_ke`,
`gia_tri_ky_nay`, `gia_tri_luy_ke` (số, dấu chấm thập phân, trống = 0).

`tracking_lan_cap_hang_thau_phu`: `ma_ncc`, `ten_ncc`, `thau_phu`(TV|VD|MT), `so_dot`(int),
`so_lan_cap_trong_dot`(int), `lan_cap_hang_luy_ke`(int, bắt buộc), `so_pdn`, `ngay_pdn`, `ghi_chu`.

Thiếu cột bắt buộc → lỗi `TRACKING_BAD_COLUMNS` (nêu tên file và cột thiếu), dừng toàn bộ.

## 2. Payload gửi server (`TrackingPayload`, validate bằng zod)

```ts
type TrackingPayload = {
  fileName: string;                 // "Du lieu luy ke.zip" hoặc "5 file"
  storagePath: string | null;       // file gốc đã tải lên bucket tracking-imports
  versions: Record<string, string>; // loại → tên file đã chọn
  debitLines: {
    company: "TV" | "VD" | "MT"; round: number; maNcc: string; tenNcc: string;
    itemName: string; occurrence: number; docDate: string | null; // ISO yyyy-mm-dd
    qtyPeriod: number; qtyCum: number; amountPeriod: number; amountCum: number; sourceRow: number;
  }[];
  supplyEvents: {
    company: "TV" | "VD" | "MT"; maNcc: string; tenNcc: string; seqCum: number; round: number | null;
    seqInRound: number | null; requestNo: string; requestDate: string | null; note: string; sourceRow: number;
  }[];
  nccInfo: { maNcc: string; file: string; fullName: string | null; address: string | null; taxCode: string | null;
    representative: string | null; contractNo: string | null; contractSignedDate: string | null; note: string | null }[];
  catalog: { maNcc: string; file: string; standardName: string; unit: string; aliases: string[] }[];
  warnings: { file: string; row?: number; code: string; message: string }[]; // ví dụ ngày trống, N nhảy số
};
```

## 3. Kết quả xem trước (`TrackingPreview`)

```ts
type TrackingPreview = {
  importId: number;
  versions: Record<string, string>;
  debitLines: Counts; supplyEvents: Counts;            // Counts = { new, changed, unchanged, removed }
  unmatchedSuppliers: { maNcc: string; tenNcc: string; suggestion: { id: string; name: string } | null }[];
  unmatchedMaterials: { maNcc: string; itemName: string; count: number; suggestion: { id: string; name: string } | null }[];
  nccInfo: { maNcc: string; supplierId: string | null; fillFields: string[]; createContract: string | null; note: string | null }[];
  alerts: { kind: "over_contract" | "outside_contract"; company: string; maNcc: string; itemName: string;
            qtyCum: number; qtyContract: number | null }[];
  warnings: TrackingPayload["warnings"];
  blockingErrors: { code: string; message: string }[]; // ví dụ trùng khoá lần cấp → không cho xác nhận
};
```

## 4. Bất biến khi áp dụng

1. Toàn bộ trong một transaction; lỗi bất kỳ → `failed`, bảng thật không đổi (FR-002, US1-4).
2. Nạp lại payload giống hệt → mọi dòng `unchanged`, không sinh thông báo mới (SC-003).
3. Dòng có trong bảng thật nhưng không có trong payload **của công ty có mặt trong payload** →
   `state = removed`. Công ty không có file trong lần nạp: giữ nguyên.
4. Không bao giờ sửa `suppliers`/`materials` ngoài các trường trống được người dùng chọn điền từ `ncc_info`.
5. Dựng lại `material_baselines` cho các công ty có mặt (research R4).
