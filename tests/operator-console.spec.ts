import { createHmac, randomUUID } from "node:crypto";
import { expect, test } from "@playwright/test";
import pg from "pg";
import { createVerificationFixture, submitAndApproveWorkspaceFixture } from "./auth-fixtures";
import { createReportFixture } from "./report-fixture";

function totp(secret: string) {
  const alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
  const binary = [...secret.replace(/=+$/, "")].map(c =>
    alphabet.indexOf(c.toUpperCase()).toString(2).padStart(5, "0"),
  ).join("");
  const key = Buffer.from((binary.match(/.{8}/g) ?? []).map(bits => parseInt(bits, 2)));
  const time = Buffer.alloc(8);
  time.writeBigUInt64BE(BigInt(Math.floor(Date.now() / 30000)));
  const hash = createHmac("sha1", key).update(time).digest();
  return (hash.readUInt32BE(hash.at(-1)! & 15) & 0x7fffffff).toString().slice(-6).padStart(6, "0");
}

test("operator console requires provisioned MFA, confirms decisions, and has no tenant file access", async ({ page, browser, baseURL, viewport }) => {
  test.setTimeout(120000);
  const owner = await createVerificationFixture();
  const applicant = await createVerificationFixture();
  const operator = await createVerificationFixture();
  const operatorContext = await browser.newContext({ baseURL, viewport });
  const operatorPage = await operatorContext.newPage();
  page.setDefaultTimeout(15000);
  operatorPage.setDefaultTimeout(15000);
  const db = new pg.Client({ connectionString: process.env.DATABASE_URL });
  let visit: Awaited<ReturnType<typeof createReportFixture>> | undefined;
  await db.connect();
  try {
    await page.goto(`/auth/confirm?token_hash=${owner.tokenHash}&type=signup`);
    await page.goto("/onboarding?intent=business");
    await page.getByLabel("Naziv firme").fill("Fiktivna firma " + randomUUID().slice(0, 8));
    const org = await submitAndApproveWorkspaceFixture(page);
    await page.goto("/operator");
    await expect(page.getByRole("heading", { name: "Stranica nije dostupna" })).toBeVisible();
    visit = await createReportFixture({ organizationId: org, ownerId: owner.id, technicianId: owner.id, systemCount: 1 });
    const photoId = randomUUID();
    await db.query(`insert into public.attachments
      (id,organization_id,visit_id,item_id,author_id,caption,visibility,expected_bytes,mime_type,state,asset_id,asset_version,format,width,height,verified_bytes)
      values($1,$2,$3,$4,$5,'Fiktivna fotografija','internal',68,'image/png','verified','fictional',1,'png',1,1,68)`,
    [photoId, org, visit.visitId, visit.itemIds[0], owner.id]);
    const revision = await impersonate(owner.id, async () =>
      (await db.query("select public.issue_report($1,$2,$3,$4) as id", [org, visit!.visitId, randomUUID(), visit!.version])).rows[0].id,
    );

    await db.query("update auth.users set email_confirmed_at=now() where id=any($1::uuid[])", [[operator.id, applicant.id]]);
    await db.query("insert into hvac_private.operator_console_accounts(user_id) values($1)", [operator.id]);
    const id = randomUUID();
    const name = "M9.3 zahtev " + id.slice(0, 6);
    await impersonate(applicant.id, () => db.query(
      "select public.request_workspace_enrollment($1,$2,'Europe/Belgrade','tim')", [id, name],
    ));
    await operatorPage.goto("/operator");
    await expect(operatorPage).toHaveURL(/\/operator\/sign-in$/);
    await operatorPage.getByLabel("Email adresa").fill(operator.email);
    await operatorPage.getByLabel("Lozinka", { exact: true }).fill(operator.password);
    await operatorPage.getByRole("button", { name: "Prijavi se", exact: true }).click();
    await expect(operatorPage.getByRole("heading", { name: "Potvrda prijave operatera" })).toBeVisible();
    await operatorPage.goto(`/operator/requests/${id}`);
    await expect(operatorPage).toHaveURL(/\/operator$/);
    await operatorPage.getByRole("button", { name: "Podesi MFA" }).click();
    const secret = await operatorPage.locator("code").textContent();
    expect(secret).toBeTruthy();
    await operatorPage.getByLabel("Jednokratni kod").fill(totp(secret!));
    await operatorPage.getByRole("button", { name: "Potvrdi kod" }).click();
    await expect(operatorPage.getByRole("heading", { name: "Zahtevi za firmu" })).toBeVisible({ timeout: 15000 });
    await operatorPage.getByRole("link", { name, exact: true }).click();
    const confirm = operatorPage.getByRole("checkbox", { name: /Potvrđujem odluku/ });
    await expect(confirm).toHaveAccessibleName(new RegExp(`${name}.*TIM`));
    await expect(confirm).toHaveAccessibleName(new RegExp(applicant.email));
    await operatorPage.getByLabel("Odluka", { exact: true }).selectOption("approved");
    await operatorPage.getByRole("button", { name: "Sačuvaj odluku" }).click();
    await expect(operatorPage.getByText("Čeka odobrenje", { exact: true })).toBeVisible();
    await confirm.check();
    await operatorPage.getByRole("button", { name: "Sačuvaj odluku" }).click();
    await expect(operatorPage.getByText("Odobren", { exact: true })).toBeVisible();
    const { rows: [audit] } = await db.query("select decided_by from hvac_private.workspace_enrollments where id=$1", [id]);
    expect(audit.decided_by).toBe(`auth:${operator.id}`);
    await operatorPage.getByRole("link", { name: "Istorija odluka" }).click();
    await expect(operatorPage.getByRole("link", { name, exact: true })).toBeVisible();
    await operatorPage.getByRole("link", { name: "Pretraga" }).click();
    await operatorPage.getByLabel("Imejl, naziv ili UUID").fill(applicant.email);
    await operatorPage.getByRole("button", { name: "Pretraži" }).click();
    await expect(operatorPage.getByRole("heading", { name: applicant.email })).toBeVisible();
    await operatorPage.goto(`/visits/${visit.visitId}`);
    await expect(operatorPage).toHaveURL(/\/onboarding$/);
    expect((await operatorContext.request.get(`/api/office/reports/${revision}/pdf`)).status()).toBe(404);
    expect((await operatorContext.request.get(`/api/field/attachments/${photoId}?visitId=${visit.visitId}`)).status()).toBe(401);
    await db.query("update hvac_private.operator_console_accounts set enabled=false where user_id=$1", [operator.id]);
    await operatorPage.goto("/operator");
    await expect(operatorPage.getByRole("heading", { name: "Stranica nije dostupna" })).toBeVisible();
  } finally {
    await operatorContext.close();
    try {
      await visit?.dispose();
    } finally {
      await db.end();
      try { await operator.dispose(); } finally {
        try { await applicant.dispose(); } finally { await owner.dispose(); }
      }
    }
  }

  async function impersonate<T>(actor: string, query: () => Promise<T>) {
    await db.query("begin");
    try {
      await db.query("set local role authenticated");
      await db.query("select set_config('request.jwt.claim.sub',$1,true)", [actor]);
      const result = await query();
      await db.query("commit");
      return result;
    } catch (error) {
      await db.query("rollback");
      throw error;
    }
  }
});
