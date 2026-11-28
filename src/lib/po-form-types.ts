// Kiểu dữ liệu và hàm dùng chung giữa trang (server) và form đơn đặt hàng (client)
export type PoFormRequestLine = {
  id: string;
  lineNo: number;
  name: string;
  unit: string;
  materialId: string | null;
  /** số duyệt (hoặc đề nghị nếu chưa có số duyệt) */
  cap: number | null;
  /** đã đặt ở các đơn khác (không tính đơn đang sửa) */
  orderedElsewhere: number;
};
export type PoFormLine = {
  key: string;
  requestLineId: string | null;
  materialId: string | null;
  name: string;
  unit: string;
  qty: string;
  /** đơn giá chưa VAT, để trống nếu chưa có */
  price: string;
  note: string;
};
export type PoFormValues = {
  poNo: string;
  orderDate: string;
  expectedDate: string;
  supplierId: string;
  companyId: string;
  note: string;
  lines: PoFormLine[];
};

let seq = 0;
const newKey = () => `l${++seq}`;
export const emptyLine = (): PoFormLine => ({
  key: newKey(),
  requestLineId: null,
  materialId: null,
  name: "",
  unit: "",
  qty: "",
  price: "",
  note: "",
});
