import { expect, test } from "@playwright/test";
import { login, watchErrors } from "./helpers";

test("sổ văn bản: thêm văn bản đến kèm tệp, tìm không dấu, sửa rồi xoá", async ({ page }, info) => {
  const errors = watchErrors(page);
  await login(page, "admin@e2e.test");

  const tag = `E2E ${info.project.name} ${Date.now()}`;
  await page.goto("/van-ban/den/moi");
  await page.getByLabel("Nội dung công văn").fill(`Thông báo họp giao ban ${tag}`);
  await page.getByLabel("Đơn vị phát hành công văn đến").fill("Sở Xây dựng E2E");
  const pdf = Buffer.from("%PDF-1.4\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF\n");
  await page.locator('input[type="file"]').setInputFiles({ name: "cong van e2e.pdf", mimeType: "application/pdf", buffer: pdf });
  await page.getByRole("button", { name: "Lưu", exact: true }).click();
  await expect(page).toHaveURL(/\/van-ban\/den$/);

  // tìm không dấu theo nội dung
  await page.goto(`/van-ban/den?q=${encodeURIComponent(`thong bao hop giao ban ${tag}`)}`);
  const row = page.getByRole("link", { name: new RegExp(`Thông báo họp giao ban ${tag}`) });
  await expect(row).toBeVisible();
  await row.click();

  // trang sửa: có tệp đã tải, sửa nội dung
  await expect(page.getByText("cong van e2e.pdf")).toBeVisible();
  await page.getByLabel("Mã công văn").fill("CV-E2E");
  await page.getByRole("button", { name: "Lưu", exact: true }).click();
  await expect(page).toHaveURL(/\/van-ban\/den$/);

  // xoá
  await page.goto(`/van-ban/den?q=${encodeURIComponent(tag)}`);
  await page.getByRole("link", { name: new RegExp(tag) }).click();
  await page.getByRole("button", { name: "Xoá văn bản" }).click();
  await page.getByRole("button", { name: "Xác nhận xoá" }).click();
  await expect(page).toHaveURL(/\/van-ban\/den$/);
  await page.goto(`/van-ban/den?q=${encodeURIComponent(tag)}`);
  await expect(page.getByText(/Không có văn bản nào khớp bộ lọc|Chưa có văn bản/)).toBeVisible();
  expect(errors).toEqual([]);
});

test("sổ văn bản đi: nhập nhiều nơi nhận", async ({ page }, info) => {
  const errors = watchErrors(page);
  await login(page, "admin@e2e.test");
  const tag = `E2E ${info.project.name} ${Date.now()}`;
  await page.goto("/van-ban/di/moi");
  await page.getByLabel("Nội dung công văn").fill(`Công văn đi ${tag}`);
  const recv = page.getByLabel("Thêm nơi nhận");
  await recv.fill("Đơn vị Một E2E");
  await recv.press("Enter");
  await recv.fill("Đơn vị Hai E2E,");
  await page.getByRole("button", { name: "Lưu", exact: true }).click();
  await expect(page).toHaveURL(/\/van-ban\/di$/);
  await page.goto(`/van-ban/di?q=${encodeURIComponent(tag)}`);
  await expect(page.getByText("Đơn vị Một E2E · Đơn vị Hai E2E")).toBeVisible();
  // dọn
  await page.getByRole("link", { name: new RegExp(tag) }).click();
  await page.getByRole("button", { name: "Xoá văn bản" }).click();
  await page.getByRole("button", { name: "Xác nhận xoá" }).click();
  await expect(page).toHaveURL(/\/van-ban\/di$/);
  expect(errors).toEqual([]);
});
