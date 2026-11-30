import { expect, test } from "@playwright/test";
import { login } from "./helpers";

// Tìm ngay khi gõ: không bấm "Lọc" mà danh sách vẫn đổi theo ô tìm kiếm.
test("gõ vào ô tìm kiếm thì tự lọc, xoá chữ thì trả lại danh sách đầy đủ", async ({ page }) => {
  await login(page, "admin@e2e.test");
  await page.goto("/vat-tu");
  const box = page.getByRole("searchbox", { name: "Tìm vật tư" });
  const count = page.locator("p[aria-live=polite]").first();
  const before = await count.innerText();

  await box.pressSequentially("zzzqqq", { delay: 40 });
  await expect(page).toHaveURL(/[?&]q=zzzqqq/, { timeout: 5000 });
  await expect(count).toHaveText(/^0 vật tư/);
  await expect(box).toBeFocused(); // gõ tiếp không bị mất con trỏ

  await box.fill("");
  await expect(page).not.toHaveURL(/[?&]q=/, { timeout: 5000 });
  await expect(count).toHaveText(before);
});

test("nhấn Enter vẫn tìm ngay và về trang 1", async ({ page }) => {
  await login(page, "admin@e2e.test");
  await page.goto("/khoi-luong?page=2");
  const box = page.getByRole("searchbox", { name: "Tìm" });
  await box.fill("zzzqqq");
  await box.press("Enter");
  await expect(page).toHaveURL(/q=zzzqqq/);
  await expect(page).not.toHaveURL(/page=/);
});

// Lọc nhiều nhà cung cấp bằng hộp kiểm ở trang Khối lượng
test("tick nhiều nhà cung cấp thì tự lọc, bỏ chọn thì về tất cả", async ({ page }) => {
  await login(page, "admin@e2e.test");
  await page.goto("/khoi-luong");
  await page.waitForLoadState("networkidle"); // chờ trang hydrate xong rồi mới bấm
  const btn = page.getByRole("button", { name: "Nhà cung cấp" });
  await expect(btn).toContainText("Mọi nhà cung cấp");
  await btn.click();
  await page.getByRole("checkbox", { name: "Công ty TNHH Thử E2E An" }).check();
  await page.getByRole("checkbox", { name: "Công ty Thử E2E Bình" }).check();
  await expect(page).toHaveURL(/ncc=.*ncc=/, { timeout: 5000 });
  await expect(btn).toContainText("2 nhà cung cấp");
  await page.getByRole("button", { name: "Bỏ chọn" }).click();
  await expect(page).not.toHaveURL(/ncc=/, { timeout: 5000 });
  await expect(btn).toContainText("Mọi nhà cung cấp");
});
