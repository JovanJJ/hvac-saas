import { expect, test } from "@playwright/test";
import { randomUUID } from "node:crypto";
import pg from "pg";
import { createVerificationFixture, submitAndApproveWorkspaceFixture } from "./auth-fixtures";

test("Solo starts once from Today and lands directly in the field form", async ({ page }) => {
  test.setTimeout(120_000);
  const owner = await createVerificationFixture();
  const db = new pg.Client({ connectionString: process.env.DATABASE_URL });
  await db.connect();
  try {
    await page.goto(`/auth/confirm?token_hash=${owner.tokenHash}&type=signup`);
    await page.goto("/onboarding?intent=business");
    await page.getByLabel("Naziv firme").fill("M10.1 Solo servis");
    const organization = await submitAndApproveWorkspaceFixture(page);
    const startLink = page.getByRole("link", { name: "Započni posetu" });
    await expect(startLink).toHaveAttribute("href", "/today/start");
    await startLink.click();
    await expect(page).toHaveURL(/\/today\/start$/);
    await expect(page.getByRole("link", { name: "Dodaj klijenta" })).toHaveAttribute("href", "/customers#new-record");

    const [customer, site, system] = [randomUUID(), randomUUID(), randomUUID()];
    const zone = "Europe/London";
    await db.query("insert into public.customers(id,organization_id,name) values($1,$2,'Fiktivni klijent')", [customer, organization]);
    await db.query("insert into public.sites(id,organization_id,customer_id,code,name,address,time_zone) values($1,$2,$3,'M101','Probna lokacija','Probna adresa',$4)", [site, organization, customer, zone]);
    await db.query("insert into public.systems(id,organization_id,site_id,code,room) values($1,$2,$3,'M101-01','Probna prostorija')", [system, organization, site]);

    await page.reload();
    await expect(page.getByText(zone, { exact: true })).toBeVisible();
    await expect(page.getByRole("group", { name: "Dodeljeni članovi tima" })).toHaveCount(0);
    await expect(page.getByText("Poseta se dodeljuje vama.")).toBeVisible();
    const formatter = new Intl.DateTimeFormat("sv-SE", { timeZone: zone, dateStyle: "short", timeStyle: "short" });
    const minute = (timestamp: number) => formatter.format(timestamp).replace(" ", "T");
    const start = await page.getByLabel("Početak", { exact: true }).inputValue();
    expect([minute(Date.now()), minute(Date.now() - 60_000)]).toContain(start);
    const originalEnd = await page.getByLabel("Završetak", { exact: true }).inputValue();
    expect(Date.parse(originalEnd + "Z") - Date.parse(start + "Z")).toBe(3_600_000);
    const end = originalEnd.slice(0, -2) + (originalEnd.endsWith("30") ? "45" : "30");
    await page.getByLabel("Završetak", { exact: true }).fill(end);
    await page.getByRole("checkbox", { name: "M101-01 · Probna prostorija" }).check();
    const operationId = await page.locator('input[name="operationId"]').inputValue();
    const payload = { siteId: site, systems: [system], visitType: "maintenance", start, end, timeZone: zone };

    await page.getByRole("button", { name: "Započni posetu" }).click();
    await expect(page).toHaveURL(new RegExp(`/visits/${operationId}$`));
    await expect(page.getByLabel("Ishod")).toBeVisible();
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);

    const startVisit = async (requestId: string) => {
      const client = new pg.Client({ connectionString: process.env.DATABASE_URL });
      await client.connect();
      try {
        await client.query("begin");
        await client.query("set local role authenticated");
        await client.query("select set_config('request.jwt.claim.sub',$1,true)", [owner.id]);
        const result = await client.query("select public.start_solo_visit($1,$2,$3) as id", [organization, requestId, payload]);
        await client.query("commit");
        return result.rows[0].id;
      } finally {
        await client.end();
      }
    };
    expect(await Promise.all([startVisit(operationId), startVisit(operationId)])).toEqual([operationId, operationId]);
    const persisted = await db.query(`
      select v.status,v.started_at,m.user_id,i.system_id,
        to_char(v.ends_at at time zone $2,'YYYY-MM-DD"T"HH24:MI') as local_end
      from public.visits v
      join public.visit_assignees a on a.visit_id=v.id
      join public.memberships m on m.id=a.membership_id
      join public.visit_items i on i.visit_id=v.id
      where v.organization_id=$1
    `, [organization, zone]);
    expect(persisted.rows).toEqual([{ status: "in_progress", started_at: expect.any(Date), user_id: owner.id, system_id: system, local_end: end }]);

    const concurrentId = randomUUID();
    expect(await Promise.all([startVisit(concurrentId), startVisit(concurrentId)]))
      .toEqual([concurrentId, concurrentId]);
    expect((await db.query(
      "select count(*)::int as count from public.visits where organization_id=$1 and id=$2",
      [organization, concurrentId],
    )).rows[0].count).toBe(1);

    await page.goto("/visits/new");
    await expect(page.getByRole("heading", { name: "Zakaži posetu" })).toBeVisible();
    await expect(page.getByRole("group", { name: "Dodeljeni članovi tima" })).toHaveCount(0);
    await page.getByLabel("Početak", { exact: true }).fill("2029-01-15T08:00");
    await page.getByLabel("Završetak", { exact: true }).fill("2029-01-15T09:00");
    await page.getByRole("checkbox", { name: "M101-01 · Probna prostorija" }).check();
    await page.getByRole("button", { name: "Sačuvaj", exact: true }).click();
    await expect(page.getByRole("status").getByText("Sačuvano.")).toBeVisible();
    expect((await db.query(`
      select v.status,m.user_id from public.visits v
      join public.visit_assignees a on a.visit_id=v.id
      join public.memberships m on m.id=a.membership_id
      where v.organization_id=$1 and v.status='scheduled'
    `, [organization])).rows).toEqual([{ status: "scheduled", user_id: owner.id }]);
  } finally {
    await db.end();
    await owner.dispose();
  }
});
