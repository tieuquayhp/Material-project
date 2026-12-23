import { expect, test } from "@playwright/test";
import { login, watchErrors } from "./helpers";

const PAGES = [
  "/tong-quan",
  "/phieu",
  "/cho-duyet",
  "/don-dat-hang",
  "/hop-dong",
  "/khoi-luong",
  "/khoi-luong?gr=vt",
  "/khoi-luong?gr=ncc",
  "/nha-cung-cap",
  "/ho-so-thanh-toan",
  "/vat-tu",
  "/thu-tuc",
  "/thong-bao",
  "/quan-tri",
];

test("các trang chính mở được, không lỗi, không tràn ngang", async ({ page }) => {
  const errors = watchErrors(page);
  await login(page, "admin@e2e.test");
  for (const path of PAGES) {
    const res = await page.goto(path);
    expect(res?.status(), path).toBeLessThan(400);
    await expect(page).toHaveURL(new RegExp(path.replace("?", "\\?")));
    await page.waitForLoadState("networkidle");
    const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
    expect(overflow, `${path} tràn ngang ${overflow}px`).toBeLessThanOrEqual(1);
  }
  expect(errors).toEqual([]);
});

test("người lập phiếu không vào được trang quản trị dữ liệu", async ({ page }) => {
  await login(page, "lap.tv@e2e.test");
  const res = await page.request.get("/api/rest/rpc/has_role?r=admin");
  expect(res.ok()).toBe(true);
  expect(await res.json()).toBe(false);
});
