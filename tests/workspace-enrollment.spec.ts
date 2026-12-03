import { randomUUID } from "node:crypto";
import { expect, test, type Page } from "@playwright/test";
import {
  createVerificationFixture,
  decideEnrollmentFixture,
  submitAndApproveWorkspaceFixture,
} from "./auth-fixtures";

async function confirm(page: Page, user: Awaited<ReturnType<typeof createVerificationFixture>>) {
  await page.goto(`/auth/confirm?token_hash=${user.tokenHash}&type=signup`);
  await expect(page).toHaveURL(/\/account$/);
}

test("pending applicants can join another team and only one operator decision wins", async ({ page, browser, baseURL, viewport }) => {
  test.setTimeout(120000);
  const employer = await createVerificationFixture();
  const applicant = await createVerificationFixture();
  const context = await browser.newContext({ baseURL, viewport });
  const employee = await context.newPage();
  const name = "Fiktivan zahtev " + randomUUID().slice(0, 6);
  async function request(name: string) {
    await employee.goto("/onboarding?intent=business");
    await employee.getByLabel("Naziv firme").fill(name);
    await employee.getByLabel("Željeni plan").selectOption("tim");
    const id = await employee.locator('input[name="operationId"]').inputValue();
    await employee.getByRole("button", { name: "Pošalji zahtev za firmu" }).click();
    await expect(employee.getByText(/^Čeka odobrenje · TIM/)).toBeVisible();
    return id;
  }
  try {
    await confirm(page, employer);
    await page.goto("/onboarding?intent=business");
    await page.getByLabel("Naziv firme").fill("Fiktivni poslodavac " + randomUUID().slice(0, 6));
    await page.getByLabel("Željeni plan").selectOption("tim");
    await submitAndApproveWorkspaceFixture(page);
    await page.goto("/settings/team");
    await page.getByLabel("Email nove osobe").fill(applicant.email);
    await page.getByRole("button", { name: "Napravi poziv" }).click();
    const link = page.getByLabel("Link poziva");
    await expect(link).toHaveValue(/\/invite\//);

    await confirm(employee, applicant);
    const pending = await request(name);
    await employee.goto("/office");
    await expect(employee).toHaveURL(/\/onboarding$/);
    await employee.goto(await link.inputValue());
    await employee.getByRole("button", { name: "Prihvati poziv" }).click();
    await expect(employee).toHaveURL(/\/today$/);
    await employee.goto("/onboarding?intent=business");
    await expect(employee.getByText(/^Čeka odobrenje · TIM/)).toBeVisible();
    await expect(employee.getByLabel("Naziv firme")).toHaveCount(0);

    expect(await decideEnrollmentFixture(pending, "declined")).toMatchObject({
      state: "declined", organization_id: null,
    });
    await employee.reload();
    await expect(employee.getByText(/^Odbijen · TIM/)).toBeVisible();
    const next = await request(name + " ponovo");
    const results = await Promise.allSettled([
      decideEnrollmentFixture(next, "approved"),
      decideEnrollmentFixture(next, "declined"),
    ]);
    const won = results.find(result => result.status === "fulfilled");
    const lost = results.find(result => result.status === "rejected");
    expect(won?.status).toBe("fulfilled");
    expect(lost?.status === "rejected" && lost.reason.code).toBe("PT409");
    if (won?.status === "fulfilled") {
      const state = won.value.state as "approved" | "declined";
      expect(await decideEnrollmentFixture(next, state)).toMatchObject({
        state, organization_id: won.value.organization_id, replayed: true,
      });
    }
    await page.goto("/onboarding?intent=business");
    await expect(page.getByText(name, { exact: true })).toHaveCount(0);
  } finally {
    await context.close();
    try { await applicant.dispose(); } finally { await employer.dispose(); }
  }
});
