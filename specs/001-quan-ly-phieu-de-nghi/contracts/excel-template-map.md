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

Mẫu Thép (`formType: "steel"`, sheet `Đợt 9-261119`): dòng vật tư từ 20, capacity 11 (20..30), cột
`B` tên, `C` SL thiết kế, `D` chiều dài, `E` đơn trọng, `F..K` các lần cấp trước (cây/kg), `L/M` luỹ kế
kỳ trước, `N` cây yêu cầu, `O` kg yêu cầu (giữ công thức), `P/Q` duyệt, `R/S` tồn kho, `T/U` luỹ kế
(giữ công thức), `V` tỉ lệ %, `W` quy cách, `X` mục đích, `Y` ngày. Hàng tiêu đề lặp `17:19`.

Quy tắc:

- Ô có công thức trong mẫu (vd `O22`, `T22`, `U22`) **không bị ghi đè**; code chỉ ghi ô đầu vào.
- Nếu số dòng > `capacity`: chèn `n - capacity` dòng sau dòng cuối, sao chép `templateRow`.
- Nếu số dòng < `capacity`: xoá giá trị dòng thừa (giữ style), không xoá dòng.
- Ô không có trong map: không chạm tới.
