import { expect, test, type Page } from "@playwright/test";
import { randomBytes, randomUUID } from "node:crypto";
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import pg from "pg";
import { createVerificationFixture, submitAndApproveWorkspaceFixture } from "./auth-fixtures";
import { createReportFixture } from "./report-fixture";

const execute = promisify(execFile);
test.skip(process.env.VISIT_DISPATCH_MAIL_ENABLED !== "true", "Local visit dispatch and inbox required.");

test("a coordinator sends only to an assigned member who can switch companies without losing a draft", async ({ page, browser, request, baseURL }, info) => {
  test.setTimeout(150_000);
  const users = await Promise.all(Array.from({ length: 4 }, () => createVerificationFixture()));
  const [owner, coordinator, technician, outsider] = users;
  const db = new pg.Client({ connectionString: process.env.DATABASE_URL });
  await db.connect();
  const contexts = await Promise.all(users.slice(1).map(() => browser.newContext({ baseURL, viewport: info.project.use.viewport })));
  const [coordPage, field, other] = await Promise.all(contexts.map(context => context.newPage()));
  const workerRole = "dispatch_test_" + randomUUID().replaceAll("-", "");
  const password = randomBytes(24).toString("hex");
  const connection = new URL(process.env.DATABASE_URL!);
  const suffix = connection.username.includes(".") ? connection.username.slice(connection.username.indexOf(".")) : "";
  connection.username = workerRole + suffix;
  connection.password = password;
  const fixtures: Awaited<ReturnType<typeof createReportFixture>>[] = [];

  async function confirm(tab: Page, user: typeof owner) {
    await tab.goto(`/auth/confirm?token_hash=${user.tokenHash}&type=signup`);
    await expect(tab).toHaveURL(/\/account$/);
  }
  async function createCompany(tab: Page, name: string, plan: "tim" | "solo") {
    await tab.goto("/onboarding?intent=business");
    await tab.getByLabel("Naziv firme").fill(name);
    await tab.getByLabel("Željeni plan").selectOption(plan);
    return submitAndApproveWorkspaceFixture(tab);
  }
  async function asActor(userId: string, sql: string, params: unknown[]) {
    await db.query("begin");
    try {
      await db.query("set local role authenticated");
      await db.query("select set_config('request.jwt.claim.sub',$1,true)", [userId]);
      const result = await db.query(sql, params);
      await db.query("commit");
      return result.rows[0].id;
    } catch (error) {
      await db.query("rollback");
      throw error;
    }
  }

  const rpc = (userId: string, org: string, visitId: string, memberId: string, operationId: string) =>
    asActor(userId, "select public.queue_visit_dispatch($1,$2,$3,$4) as id", [org, visitId, memberId, operationId]);

  try {
    await db.query(`create role ${pg.escapeIdentifier(workerRole)} login password ${pg.escapeLiteral(password)} in role hvac_invitation_sender`);
    await Promise.all([confirm(page, owner), confirm(coordPage, coordinator), confirm(field, technician), confirm(other, outsider)]);
    const company = "Fiktivna TIM otprema";
    const org = await createCompany(page, company, "tim");
    const otherOrg = await createCompany(field, "Fiktivna Solo firma tehničara", "solo");
    const memberIds = [randomUUID(), randomUUID(), randomUUID()];
    for (const [index, user] of [coordinator, technician, outsider].entries()) {
      await db.query("insert into public.memberships(id,organization_id,user_id,role) values($1,$2,$3,$4)",
        [memberIds[index], org, user.id, index === 0 ? "coordinator" : "technician"]);
    }
    const visit = await createReportFixture({ organizationId: org, ownerId: owner.id, technicianId: technician.id, systemCount: 1, submitted: false });
    fixtures.push(visit);
    const localVisit = await createReportFixture({ organizationId: otherOrg, ownerId: technician.id, technicianId: technician.id, systemCount: 1, submitted: false });
    fixtures.push(localVisit);
    const visitPath = `/visits/${visit.visitId}`;
    const schedulePath = `/schedule/${visit.visitId}`;
    await expect(rpc(coordinator.id, org, visit.visitId, memberIds[1], randomUUID()))
      .rejects.toMatchObject({ message: "dispatch_pilot_disabled" });
    await db.query("insert into hvac_private.visit_dispatch_pilots values($1)", [org]);
    const dispatchForm = (tab: Page) => tab.getByRole("form", { name: "Slanje linka za posetu" });
    await page.goto(schedulePath);
    await expect(dispatchForm(page)).toBeVisible();
    await coordPage.goto(schedulePath);
    const form = dispatchForm(coordPage);
    await expect(form.getByRole("option")).toHaveCount(2);
    await form.getByLabel("Primalac linka").selectOption(memberIds[1]);

    await form.evaluate((element) => {
      const extra = document.createElement("input");
      extra.name = "email";
      extra.value = "arbitrary@hvac.example.invalid";
      extra.type = "hidden";
      element.append(extra);
    });
    await form.getByRole("button", { name: "Pošalji link za posetu" }).click();
    await expect(form.getByRole("alert")).toContainText("Izaberite dodeljenog člana");
    expect((await db.query("select count(*)::int n from hvac_private.visit_dispatch_mail where visit_id=$1", [visit.visitId])).rows[0].n).toBe(0);
    await expect(rpc(coordinator.id, org, visit.visitId, memberIds[2], randomUUID())).rejects.toMatchObject({ code: "22023" });
    await expect(rpc(technician.id, org, visit.visitId, memberIds[1], randomUUID())).rejects.toMatchObject({ code: "42501" });

    await coordPage.reload();
    await form.getByLabel("Primalac linka").selectOption(memberIds[1]);
    const op = await form.locator('input[name="operationId"]').inputValue();
    await form.getByRole("button", { name: "Pošalji link za posetu" }).click();
    const deliverySection = page.getByRole("region", { name: "Isporuka linkova za posetu" });
    await expect(coordPage.getByRole("region", { name: "Isporuka linkova za posetu" }).getByText(/Čeka slanje/)).toBeVisible();
    expect(await rpc(coordinator.id, org, visit.visitId, memberIds[1], op)).toBe(op);

    const output = await execute(process.execPath, ["--import", "tsx", "src/invitation-mail/main.ts", "--once"], {
      env: { ...process.env, APP_URL: baseURL, INVITATION_MAIL_DATABASE_URL: connection.href },
    }).catch(() => { throw new Error("The restricted mail worker failed."); });
    expect(output.stdout).toContain('"visitDispatch":"accepted"');
    await page.reload();
    await expect(deliverySection.getByText(/SMTP server je prihvatio poruku/)).toBeVisible();
    const inbox = "http://127.0.0.1:9001/api/v1/mailbox/" + technician.email.split("@")[0];
    await expect.poll(async () => (await (await request.get(inbox)).json()).length).toBe(1);
    const [entry] = await (await request.get(inbox)).json();
    const message = await (await request.get(`${inbox}/${entry.id}`)).json();
    expect(message.body.text.trim()).toBe(
      `Firma ${company} vam je dodelila servisnu posetu. Otvorite je uz prijavu:\n${baseURL}${visitPath}`,
    );
    const signedOut = await browser.newPage({ baseURL });
    try {
      await signedOut.goto(visitPath);
      await expect(signedOut).toHaveURL(`${baseURL}/sign-in?next=${encodeURIComponent(visitPath)}`);
    } finally {
      await signedOut.close();
    }
    await other.goto(visitPath);
    await expect(other.getByRole("heading", { name: "Stranica nije dostupna" })).toBeVisible();

    await field.goto("/today");
    const localCard = field.getByRole("article").filter({ has: field.getByRole("heading", { name: localVisit.siteName, exact: true }) });
    await localCard.getByRole("button", { name: "Preuzmi za rad bez veze" }).click();
    await expect(localCard.getByText("Dostupno bez veze · lokalni unos")).toBeVisible();
    await field.goto(`/offline/v2/index.html?visit=${localVisit.visitId}`);
    const editor = field.getByRole("region", { name: "Unos KL-01", exact: true });
    await editor.getByLabel("Nalaz", { exact: true }).fill("Lokalni nacrt pre promene firme");
    await expect(editor.getByRole("status")).toContainText("Sačuvano na telefonu");
    await field.goto(visitPath);
    await expect(field.getByRole("heading", { name: "Izaberite firmu za ovu posetu" })).toBeVisible();
    await expect(field.getByText(visit.siteName, { exact: true })).toHaveCount(0);
    await field.getByRole("button", { name: `Otvori ${company}`, exact: true }).click();
    const guard = field.getByRole("dialog");
    await expect(guard).toBeVisible();
    await guard.getByRole("button", { name: "Zadrži na uređaju i nastavi", exact: true }).click();
    await expect(field.getByRole("heading", { name: `Servisna poseta · ${visit.siteName}` })).toBeVisible();
    await field.goto(schedulePath);
    await expect(dispatchForm(field)).toHaveCount(0);
    await field.goto("/account");
    await field.getByRole("button", { name: "Otvori Fiktivna Solo firma tehničara" }).click();
    await expect(field).toHaveURL(/\/today$/);
    await field.goto(`/offline/v2/index.html?visit=${localVisit.visitId}`);
    await expect(editor.getByLabel("Nalaz", { exact: true })).toHaveValue("Lokalni nacrt pre promene firme");

    const mailState = async (id: string) => (await db.query(
      "select state,attempts from hvac_private.visit_dispatch_mail where operation_id=$1", [id],
    )).rows[0];
    const age = (id: string) => db.query(
      "update hvac_private.visit_dispatch_mail set created_at=now()-interval '2 minutes' where operation_id=$1", [id],
    );
    const updateSchedule = async (kind: string, data: unknown) => {
      const { rows: [{ version }] } = await db.query("select version from public.visits where id=$1", [visit.visitId]);
      return asActor(coordinator.id, "select public.schedule_visit_command($1,$2,$3,$4,$5,$6) as id",
        [org, visit.visitId, randomUUID(), kind, version, JSON.stringify(data)]);
    };
    const snapshot = async () => (await db.query(`
      select (select count(*)::int from public.visits where organization_id=$1) visits,
        (select count(*)::int from public.memberships where organization_id=$1) members
    `, [org])).rows[0];
    const before = await snapshot();
    await age(op);
    const uncertain = randomUUID();
    await rpc(coordinator.id, org, visit.visitId, memberIds[1], uncertain);
    // Rewriting the same assignment set must keep its queued delivery.
    await updateSchedule("reassign", { members: [memberIds[1]] });
    expect(await mailState(uncertain)).toEqual({ state: "queued", attempts: 0 });
    const sender = new pg.Client({ connectionString: connection.href });
    await sender.connect();
    try {
      async function finish(outcome: string) {
        const { rows: [{ job }] } = await sender.query("select hvac_mail.claim_visit_dispatch() as job");
        expect(job.id).toBe(uncertain);
        const { rows: [prepared] } = await sender.query("select hvac_mail.prepare_visit_dispatch($1,$2) as job", [job.id, job.lease]);
        expect(prepared.job).toMatchObject({ email: technician.email, visitId: visit.visitId });
        const { rows: [finished] } = await sender.query("select hvac_mail.finish_visit_dispatch($1,$2,$3,null) as state", [job.id, job.lease, outcome]);
        return finished.state;
      }
      expect(await finish("retry")).toBe("queued");
      await page.reload();
      await expect(deliverySection.getByText(/Sledeći pokušaj/)).toBeVisible();
      expect((await sender.query("select hvac_mail.claim_visit_dispatch() as job")).rows[0].job).toBeNull();
      await db.query("update hvac_private.visit_dispatch_mail set available_at=now() where operation_id=$1", [uncertain]);
      expect(await finish("unknown")).toBe("unknown");
      expect((await sender.query("select hvac_mail.claim_visit_dispatch() as job")).rows[0].job).toBeNull();
    } finally {
      await sender.end();
    }
    await age(uncertain);
    await expect(asActor(owner.id, "select public.retry_visit_dispatch($1,$2,$3,$4,$5,false) as id",
      [org, visit.visitId, memberIds[1], randomUUID(), uncertain])).rejects.toMatchObject({ message: "dispatch_confirmation_required" });
    await page.reload();
    await expect(deliverySection.getByText(/Ishod slanja nije poznat/)).toBeVisible();
    const retry = deliverySection.locator("form").filter({ has: page.getByRole("button", { name: "Pokušaj ponovo", exact: true }) });
    await retry.getByRole("checkbox").check();
    const replacement = await retry.locator('input[name="operationId"]').inputValue();
    await retry.getByRole("button", { name: "Pokušaj ponovo", exact: true }).click();
    await expect.poll(() => mailState(replacement)).toEqual({ state: "queued", attempts: 0 });
    expect(await asActor(owner.id, "select public.retry_visit_dispatch($1,$2,$3,$4,$5,true) as id",
      [org, visit.visitId, memberIds[1], replacement, uncertain])).toBe(replacement);
    expect((await db.query("select count(*)::int n from hvac_private.visit_dispatch_mail where retry_of=$1", [uncertain])).rows[0].n).toBe(1);

    await updateSchedule("reassign", { members: [memberIds[2]] });
    expect(await mailState(replacement)).toEqual({ state: "expired", attempts: 0 });
    await field.goto(visitPath);
    await expect(field.getByRole("heading", { name: "Stranica nije dostupna" })).toBeVisible();
    const cancelled = randomUUID();
    await rpc(coordinator.id, org, visit.visitId, memberIds[2], cancelled);
    await updateSchedule("cancel", { reason: "Fiktivno otkazivanje" });
    expect(await mailState(cancelled)).toEqual({ state: "expired", attempts: 0 });
    expect(await snapshot()).toEqual(before);
    expect((await (await request.get(inbox)).json()).length).toBe(1);

  } finally {
    for (const context of contexts) await context.close();
    for (const fixture of fixtures) await db.query("delete from hvac_private.schedule_events where visit_id=$1", [fixture.visitId]);
    await db.query(`drop role if exists ${pg.escapeIdentifier(workerRole)}`);
    await db.end();
    for (const fixture of fixtures.reverse()) await fixture.dispose();
    for (const user of users) await user.dispose();
  }
});
