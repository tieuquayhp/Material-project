import { expect, test } from "@playwright/test";
import { login, PASSWORD } from "./helpers";

test("chưa đăng nhập bị chuyển về trang đăng nhập", async ({ page }) => {
  await page.goto("/hop-dong");
  await expect(page).toHaveURL(/dang-nhap/);
});

test("API dữ liệu từ chối khi chưa đăng nhập", async ({ request }) => {
  const res = await request.get("/api/rest/suppliers?select=id");
  expect(res.status()).toBe(401);
});

test("sai mật khẩu báo lỗi, đúng thì vào được, đăng xuất thì mất phiên", async ({ page }) => {
  await page.goto("/dang-nhap");
  await page.getByLabel("Email").fill("admin@e2e.test");
  await page.getByLabel("Mật khẩu").fill("sai-mat-khau");
  await page.getByRole("button", { name: "Đăng nhập" }).click();
  await expect(page.locator("p[role=alert]")).toBeVisible();
  await expect(page).toHaveURL(/dang-nhap/);

  await login(page, "admin@e2e.test", PASSWORD);
  const cookies = await page.context().cookies();
  const session = cookies.find((c) => c.name === "mp_session");
  expect(session?.httpOnly).toBe(true);

  const me = await page.request.get("/api/auth/me");
  expect(me.ok()).toBe(true);
  expect((await me.json()).user?.email).toBe("admin@e2e.test");

  await page.request.post("/api/auth/logout");
  await page.goto("/hop-dong");
  await expect(page).toHaveURL(/dang-nhap/);
});

test("tài khoản ngừng dùng không đăng nhập được", async ({ page }) => {
  await page.goto("/dang-nhap");
  await page.getByLabel("Email").fill("ngung@e2e.test");
  await page.getByLabel("Mật khẩu").fill(PASSWORD);
  await page.getByRole("button", { name: "Đăng nhập" }).click();
  await expect(page.locator("p[role=alert]")).toBeVisible();
  await expect(page).toHaveURL(/dang-nhap/);
});

test.describe("khi trình duyệt chưa chạy JS", () => {
  test.use({ javaScriptEnabled: false });

  test("form vẫn đăng nhập được và mật khẩu không lộ trên địa chỉ", async ({ page }) => {
    await page.goto("/dang-nhap");
    await page.getByLabel("Email").fill("lap.tv@e2e.test");
    await page.getByLabel("Mật khẩu").fill("sai-mat-khau");
    await page.getByRole("button", { name: "Đăng nhập" }).click();
    await expect(page).toHaveURL(/\/dang-nhap\?loi=INVALID$/);
    expect(page.url()).not.toContain("sai-mat-khau");

    await page.getByLabel("Email").fill("lap.tv@e2e.test");
    await page.getByLabel("Mật khẩu").fill(PASSWORD);
    await page.getByRole("button", { name: "Đăng nhập" }).click();
    await expect(page).toHaveURL(/\/tong-quan$/);
    expect(page.url()).not.toContain(PASSWORD);
  });
});
