import { expect, test } from "@playwright/test";
import { login, watchErrors } from "./helpers";

test("lập hợp đồng, tải file scan lên và mở lại được", async ({ page, context }, info) => {
  const errors = watchErrors(page);
  await login(page, "admin@e2e.test");

  const no = `E2E-${info.project.name}-${Date.now()}`;
  await page.goto("/hop-dong/moi");
  await page.getByLabel("Số hợp đồng").fill(no);
  await page.getByLabel("Nhà cung cấp").selectOption({ label: "Công ty TNHH Thử E2E An" });
  await page.getByLabel("Ngày ký").fill("2026-11-01");
  await page.getByLabel("Hiệu lực từ").fill("2026-11-01");
  await page.getByLabel("Hiệu lực đến").fill("2027-10-31");
  await page.getByPlaceholder("Gõ mã hoặc tên vật tư").first().fill("E2E-GIAY – Giầy bảo hộ thử E2E");
  await page.getByLabel("Khối lượng").first().fill("120");
  const save = page.getByRole("button", { name: "Lưu hợp đồng" });
  await save.evaluate((e) => e.scrollIntoView({ block: "center" }));
  await save.click();

  await expect(page).toHaveURL(/\/hop-dong\/[0-9a-f-]{36}$/);
  await expect(page.getByText(no).first()).toBeVisible();
  await expect(page.getByText("Giầy bảo hộ thử E2E").first()).toBeVisible();

  // tải file scan (đi qua /api/storage/upload → thư mục file trên NAS)
  const pdf = Buffer.from("%PDF-1.4\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF\n");
  await page.locator('input[type="file"]').setInputFiles({ name: "scan hợp đồng.pdf", mimeType: "application/pdf", buffer: pdf });
  await expect(page.getByText("Đã tải 1 file")).toBeVisible();
  // danh sách cập nhật bằng router.refresh; tải lại trang để kiểm dữ liệu đã lưu thật
  await page.reload();
  const fileBtn = page.getByRole("button", { name: "scan hợp đồng.pdf", exact: true });
  await expect(fileBtn).toBeVisible();

  // mở file: app xin link ký tạm rồi mở tab mới; link phải trả đúng nội dung
  const signed = page.waitForResponse((r) => r.url().includes("/api/storage/sign") && r.request().method() === "POST");
  const popupPromise = context.waitForEvent("page");
  await fileBtn.click();
  const body = await (await signed).json();
  const url: string = body.signedUrl;
  expect(url).toMatch(/\/api\/storage\/object\?t=/);
  const res = await page.request.get(url);
  expect(res.status()).toBe(200);
  expect((await res.body()).subarray(0, 8).toString()).toBe("%PDF-1.4");
  await (await popupPromise).close();

  // link giả mạo bị từ chối
  const bad = await page.request.get("/api/storage/object?t=abc.def.ghi");
  expect(bad.status()).toBeGreaterThanOrEqual(400);

  expect(errors).toEqual([]);
});

test("người lập phiếu không tải được file vào hợp đồng", async ({ page }) => {
  await login(page, "lap.tv@e2e.test");
  const res = await page.request.post("/api/storage/upload?bucket=contract-files&path=x/y.pdf", {
    headers: { "content-type": "application/pdf" },
    data: Buffer.from("%PDF-1.4"),
  });
  expect(res.ok()).toBe(false);
});
