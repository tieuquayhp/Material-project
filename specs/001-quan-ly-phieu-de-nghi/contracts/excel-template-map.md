# Contract: Bản đồ ô mẫu Excel (`templates/excel/*.map.json`)

Mỗi mẫu có một file cấu hình; code xuất file chỉ ghi vào các ô khai báo ở đây (constitution III, IV).
Toạ độ dưới đây lấy từ 2 file mẫu gốc, sẽ chốt lại trên bản "mẫu sạch".

```jsonc
{
  "formType": "other",                 // "steel" | "other"
  "sheet": "30052026",                 // tên sheet; sai tên → lỗi TEMPLATE_SHEET_NOT_FOUND
  "header": {
    "companyTitle":   { "cell": "A1", "format": "CÔNG TY {companyNameUpper}" },
    "requestNo":      { "cell": "B2", "format": "Số: {requestNo}" },
    "dateLine":       { "cell": "G3", "format": "Long Phú, ngày {dd} tháng {mm} năm {yyyy}" },
    "round":          { "cell": "A6", "format": "Lần {round} - Tháng {mm}/{yyyy}" },
    "requester":      { "cell": "B9",  "format": "Người đề nghị: {requesterName}" },
    "position":       { "cell": "B10", "format": "Chức vụ: {requesterPosition}" },
    "project":        { "cell": "B11", "format": "Dự án: {projectName}" },
    "workItem":       { "cell": "B12", "format": "Hạng mục: {workItemName}" },
    "deliveryPlace":  { "cell": "A29", "format": "- Địa điểm giao hàng: {deliveryPlace}" },
    "receiver":       { "cell": "A30", "format": "- Người nhận hàng: {receiverName}" },
    "debitCompany":   { "cell": "A31", "format": "- Số vật tư nói trên sẽ được phân bổ cho Công ty {debitCompany} …" }
  },
  "lines": {
    "firstRow": 16,                    // dòng vật tư đầu tiên
    "capacity": 13,                    // số dòng có sẵn trong mẫu (16..28)
    "templateRow": 16,                 // dòng dùng làm mẫu style/công thức khi chèn
    "columns": {
      "lineNo": "A", "name": "B", "unit": "C",
      "qtyRequested": "D", "qtyApproved": "E",
      "specText": "F", "purpose": "G", "neededDate": "I"
    },
    "mergePerRow": ["G:H"]             // ô gộp cần tạo lại cho dòng chèn thêm
  },
  "signatures": {
    "step:bdh_vat_tu":  "A40",
    "step:chi_huy_truong": "F40",
    "requester": "H40"
  }
}
```

Mẫu Thép (`formType: "steel"`, sheet `Đợt 9-261119`, bản người dùng gửi lại 2026-11-28, cột A..S,
vùng in `$A$1:$S$48`, lặp tiêu đề `17:19`): dòng vật tư 20..30 (capacity 11).

| Cột | Nội dung | Ghi |
|-----|----------|-----|
| A | STT | ghi |
| B | Tên vật tư | ghi |
| C | SL thiết kế (tấn) | **gộp dọc C20:C30**, một giá trị cho cả phiếu |
| D | Quy cách / chiều dài cây (md) | ghi |
| E | Đơn trọng (kg/m) | ghi |
| F / G | KL cấp đến CT hết kỳ trước (cây / kg) | ghi (từ luỹ kế `prev_pcs`, `prev_kg`) |
| H | Kỳ này – Yêu cầu (cây) | ghi |
| I | Kỳ này – Yêu cầu (kg) | **giữ công thức** `=+ROUND(H*$E*$D,0)` (dòng 20–21 trong mẫu đang là số, ghi giá trị) |
| J / K | Kỳ này – Duyệt (cây / kg) | ghi (K = J × E × D, tính ở app) |
| L / M | Tồn kho (cây / kg) | ghi |
| N / O | Luỹ kế đã cấp và đề xuất | **giữ công thức** `=+F+H`, `=+G+I` |
| P | Tỉ lệ % | **gộp dọc P20:P30** |
| Q | Nhãn hiệu, quy cách | gộp `Q20:Q21`, `Q22:Q30` trong mẫu; app gộp lại theo nhóm giá trị giống nhau |
| R | Mục đích sử dụng | **gộp dọc R20:R30** |
| S | Ngày đề nghị cấp | **gộp dọc S20:S30** |

Chân phiếu: địa điểm giao hàng `A32`, người nhận `C33`, báo nợ cho công ty `A34`; chữ ký: BĐH/Bộ phận
vật tư `A43`, Chỉ huy trưởng `K43`, Người đề nghị `R43`; dòng 45: PTGĐ `A45`, Phòng Xây lắp `E45`,
Phòng Kinh doanh `K45`.

Khi chèn dòng, các ô gộp dọc của khối dòng vật tư (C, P, R, S và Q) MUST được kéo dài theo.
Mẫu còn ~805 defined name ẩn thừa (`__`, `…tu4`): bản "mẫu sạch" sẽ bỏ chúng.

Quy tắc:

- Ô có công thức trong mẫu (vd `O22`, `T22`, `U22`) **không bị ghi đè**; code chỉ ghi ô đầu vào.
- Nếu số dòng > `capacity`: chèn `n - capacity` dòng sau dòng cuối, sao chép `templateRow`.
- Nếu số dòng < `capacity`: xoá giá trị dòng thừa (giữ style), không xoá dòng.
- Ô không có trong map: không chạm tới.
