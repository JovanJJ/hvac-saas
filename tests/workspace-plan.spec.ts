import { randomUUID } from "node:crypto";
import { expect, test } from "@playwright/test";
import { createVerificationFixture, submitAndApproveWorkspaceFixture } from "./auth-fixtures";
import { createReportFixture } from "./report-fixture";
import { openWorkspaceControls } from "./staff-controls";

test("operator plan round trip preserves visits, issued revision and the local field draft", async ({ page, context }) => {
  test.setTimeout(120000);
  const owner = await createVerificationFixture();
  const fixtures: Awaited<ReturnType<typeof createReportFixture>>[] = [];
  try {
    await page.goto(`/auth/confirm?token_hash=${owner.tokenHash}&type=signup`);
    await page.goto("/onboarding?intent=business");
    await page.getByLabel("Naziv firme").fill("M8.3 plan " + randomUUID().slice(0, 6));
    await submitAndApproveWorkspaceFixture(page);
    await expect(page).toHaveURL(/\/office$/);
    const org = (await context.cookies()).find(c => c.name === `teren_workspace_${owner.id}`)!.value;
    const fixtureOptions = { organizationId: org, ownerId: owner.id, technicianId: owner.id, systemCount: 1 };
    const issued = await createReportFixture(fixtureOptions);
    fixtures.push(issued);
    const open = await createReportFixture({ ...fixtureOptions, submitted: false });
    fixtures.push(open);
    const db = issued.db;
    await db.query("begin");
    try {
      await db.query("set local role authenticated");
      await db.query("select set_config('request.jwt.claim.sub',$1,true)", [owner.id]);
      await db.query("select public.issue_report($1,$2,$3,$4)", [org, issued.visitId, randomUUID(), issued.version]);
      await db.query("commit");
    } catch (error) {
      await db.query("rollback");
      throw error;
    }
    const persisted = async () => ({
      company: (await db.query("select * from public.organizations where id=$1", [org])).rows,
      visits: (await db.query("select * from public.visits where organization_id=$1 order by id", [org])).rows,
      revisions: (await db.query("select * from public.report_revisions where organization_id=$1 order by id", [org])).rows,
    });
    const before = await persisted();
    expect(before.revisions).toHaveLength(1);

    const change = async (version: number, plan: string, seats: number, operation: string, apply = true, reviewed = false) =>
      (await db.query("select hvac_operator.change_workspace_plan($1,$2,$3,$4,$5,$6,$7) as result", [org, version, plan, seats, operation, apply, reviewed])).rows[0].result;
    const upgrade = randomUUID();
    expect(await change(1, "tim", 5, upgrade)).toMatchObject({ state: "applied", current: { version: 2 } });
    expect(await change(1, "tim", 5, upgrade)).toMatchObject({ state: "replayed", applied: { version: 2 } });
    expect(await change(1, "solo", 1, randomUUID(), false, true)).toMatchObject({ state: "blocked", blockers: ["stale_version"] });
    await page.goto("/settings/workspace");
    await expect(page.getByText("TIM", { exact: true })).toBeVisible();
    await openWorkspaceControls(page);
    await expect(page.getByRole("link", { name: "Tim i pozivi", exact: true })).toBeVisible();

    await page.goto("/today");
    const card = page.getByRole("article").filter({ has: page.getByRole("heading", { name: open.siteName, exact: true }) });
    await card.getByRole("button", { name: "Preuzmi za rad bez veze", exact: true }).click();
    await expect(card.getByText("Dostupno bez veze · lokalni unos", { exact: true })).toBeVisible();
    await page.goto(`/offline/v2/index.html?visit=${open.visitId}`);
    await context.route("**/api/field/sync", route => route.abort());
    const editor = page.getByRole("region", { name: /^Unos / }).first();
    const finding = editor.getByLabel("Nalaz", { exact: true });
    await context.setOffline(true);
    await finding.fill("Fiktivan nalaz sačuvan na uređaju");
    await expect(editor.getByText("Sačuvano na telefonu · nije poslato.", { exact: true })).toBeVisible();
    const downgrade = randomUUID();
    expect(await change(2, "solo", 1, downgrade, true)).toMatchObject({ state: "blocked", blockers: ["review_offline_work_with_owner"] });
    // The only member is the author and retains the same assignment. Their device work is kept.
    expect(await change(2, "solo", 1, downgrade, true, true)).toMatchObject({ state: "applied", current: { version: 3 } });
    const reconnected = page.waitForResponse(response => response.url().endsWith("/api/field/offline-context") && response.ok());
    await context.setOffline(false);
    const payload = await (await reconnected).json();
    expect(payload.identity).toMatchObject({ plan: "solo", planVersion: 3, userId: owner.id });
    expect(payload.assignments).toContain(open.visitId);
    await expect(finding).toHaveValue("Fiktivan nalaz sačuvan na uređaju");
    await page.goto("/settings/workspace");
    await expect(page.getByText("Solo", { exact: true })).toBeVisible();
    await openWorkspaceControls(page);
    await expect(page.getByRole("link", { name: "Tim i pozivi", exact: true })).toHaveCount(0);
    expect(await persisted()).toEqual(before);
    const audit = (await db.query("select operator_login,after_plan from hvac_private.workspace_plan_events where organization_id=$1 order by changed_at", [org])).rows;
    expect(audit.map(row => row.after_plan.version)).toEqual([2, 3]);
    expect(audit.every(row => typeof row.operator_login === "string" && row.operator_login.length > 0)).toBe(true);
  } finally {
    await context.setOffline(false);
    try {
      for (const fixture of fixtures.reverse()) await fixture.dispose();
    } finally {
      await owner.dispose();
    }
  }
});
