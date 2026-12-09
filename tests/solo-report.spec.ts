import { expect, test } from "@playwright/test";
import { randomUUID } from "node:crypto";
import { writeFile } from "node:fs/promises";
import sharp from "sharp";
import { v2 as cloudinary } from "cloudinary";
import { cloudinarySettings } from "../lib/cloudinary-settings";
import { createVerificationFixture, submitAndApproveWorkspaceFixture } from "./auth-fixtures";
import { createReportFixture } from "./report-fixture";
import { workerClient } from "../src/worker/client";
import { claimJob, processJob } from "../src/worker/runner";

for (const offline of [false, true]) {
  test(`Solo owner submits ${offline ? "offline" : "online"} findings and issues one customer PDF`, async ({ page, context, browser }, info) => {
    test.setTimeout(180_000);
    const owner = await createVerificationFixture();
    let fixture: Awaited<ReturnType<typeof createReportFixture>> | undefined;
    let worker: Awaited<ReturnType<typeof workerClient>> | undefined;
    try {
      await page.goto(`/auth/confirm?token_hash=${owner.tokenHash}&type=signup`);
      await page.goto("/onboarding?intent=business");
      await page.getByLabel("Naziv firme").fill("Fiktivni Solo M10.2");
      const org = await submitAndApproveWorkspaceFixture(page);
      fixture = await createReportFixture({ organizationId: org, ownerId: owner.id, technicianId: owner.id, submitted: false });
      const visit = `/visits/${fixture.visitId}`;
      await fixture.db.query("update public.visit_items set outcome='pending' where visit_id=$1", [fixture.visitId]);
      await page.reload();
      if (offline) {
        const card = page.getByRole("article").filter({ has: page.getByRole("heading", { name: fixture.siteName, exact: true }) });
        await card.getByRole("button", { name: "Preuzmi za rad bez veze", exact: true }).click();
        await expect(card.getByText("Dostupno bez veze · lokalni unos", { exact: true })).toBeVisible();
        await context.setOffline(true);
      }
      await page.goto(visit, { waitUntil: "domcontentloaded" });
      const reviewLink = page.getByRole("link", { name: "Pregledaj i izdaj izveštaj", exact: true });
      await expect(reviewLink).toHaveCount(0);
      const submit = page.getByRole("button", { name: offline ? "Pripremi predaju kancelariji" : "Predaj kancelariji", exact: true });
      await submit.click();
      await expect(page.getByRole("alert").filter({ hasText: "Unesite ishod za svaki sistem" })).toBeVisible();

      const outcomes = ["serviced", "serviced", "repair_needed", "no_access"];
      for (const [index, outcome] of outcomes.entries()) {
        const code = `KL-0${index + 1}`;
        const editor = page.getByRole(offline ? "region" : "form", { name: `Unos ${code}`, exact: true });
        await editor.getByLabel("Ishod", { exact: true }).selectOption(outcome);
        if (index < 2) await editor.getByLabel("Obavljeni radovi", { exact: true }).fill(`Očišćen filter · ${code}`);
        if (offline) await expect(editor.getByRole("status")).toContainText("Sačuvano na telefonu");
        const version = await editor.getAttribute("data-version");
        await editor.getByRole("button", { name: offline ? "Pripremi za slanje" : `Sačuvaj ${code}`, exact: true }).click();
        if (offline) await expect(editor.getByRole("status")).toContainText("Čeka slanje");
        else {
          await expect(editor).toHaveAttribute("data-version", String(Number(version) + 1));
          await expect(editor.getByText(`Autor: ${owner.email}`, { exact: false })).toBeVisible();
        }
      }

      const caption = "Fiktivna fotografija · čist filter";
      const panel = page.getByRole("region", { name: offline ? "Fotografije na telefonu KL-01" : "Fotografije KL-01", exact: true });
      const photo = await sharp({ create: { width: 160, height: 100, channels: 3, background: "#165d4c" } }).png().toBuffer();
      await panel.getByLabel("Izaberite fotografiju", { exact: true }).setInputFiles({ name: "fictional.png", mimeType: "image/png", buffer: photo });
      await panel.getByLabel("Opis fotografije", { exact: true }).fill(caption);
      await panel.getByLabel("Vidljivost fotografije", { exact: true }).selectOption("customer");
      await panel.getByRole("button", { name: offline ? "Sačuvaj fotografiju na telefonu" : "Dodaj fotografiju", exact: true }).click();
      if (offline) await expect(panel.getByText(caption, { exact: false }).first()).toBeVisible();
      else {
        await expect(panel.getByRole("img", { name: caption, exact: true })).toBeVisible({ timeout: 25000 });
        const version = (await fixture.db.query("select version from public.visits where id=$1", [fixture.visitId])).rows[0].version;
        await expect(submit.locator("..").locator('input[name="version"]')).toHaveValue(String(version));
      }

      await submit.click();
      if (offline) {
        await expect(page.getByRole("status").filter({ hasText: "Predaja čeka slanje" })).toBeVisible();
        expect((await fixture.db.query("select status from public.visits where id=$1", [fixture.visitId])).rows[0].status).toBe("in_progress");
        await expect(reviewLink).toHaveCount(0);
        await context.setOffline(false);
        await expect(page.getByText("Poseta je predata ili izdata. Dostupan je samo pregled.")).toBeVisible({ timeout: 45000 });
        await page.getByRole("link", { name: "Otvori posetu uz vezu", exact: true }).click();
      }

      await expect(reviewLink).toHaveAttribute("href", `${visit}/review`);
      expect((await fixture.db.query("select status,submitted_by from public.visits where id=$1", [fixture.visitId])).rows[0]).toEqual({ status: "submitted", submitted_by: owner.id });
      await reviewLink.click();
      await expect(page.locator('dl[aria-label="Pregled rezultata"] dd')).toHaveText(["4", "3", "2"]);
      await expect(page.getByRole("img", { name: caption, exact: true })).toBeVisible();
      await page.getByRole("link", { name: "Pregled za klijenta", exact: true }).click();
      await expect(page.getByRole("heading", { name: "Pregled za klijenta" })).toBeVisible();
      await page.goto(`${visit}/review`);
      await page.getByRole("button", { name: "Izdaj izveštaj", exact: true }).click();
      await expect(page).toHaveURL(/\/office\/reports\/[a-f0-9-]+#revision-delivery$/);
      const revisionId = new URL(page.url()).pathname.split("/").at(-1)!;

      worker = await workerClient();
      const reportDb = fixture.db;
      const client = worker;
      await expect.poll(async () => {
        const job = await claimJob(client, revisionId);
        if (job) await processJob(client, job);
        const { rows } = await reportDb.query(
          "select state, last_error from hvac_private.render_jobs where revision_id=$1",
          [revisionId],
        );
        return rows[0];
      }, { timeout: 45_000, intervals: [500, 1500, 3000] }).toEqual({ state: "ready", last_error: null });
      await expect(page.getByRole("link", { name: "Preuzmi PDF", exact: true })).toBeVisible({ timeout: 15_000 });
      await page.getByRole("button", { name: "Napravi link za klijenta", exact: true }).click();
      await expect(page.getByLabel("Link za kopiranje", { exact: true })).toBeVisible();
      const recipientUrl = await page.getByLabel("Link za kopiranje", { exact: true }).inputValue();
      const guest = await browser.newContext();
      try {
        const customer = await guest.newPage();
        await customer.goto(recipientUrl);
        await expect(customer.getByRole("article").getByRole("definition")).toHaveText(["4", "3", "2"]);
        const path = await customer.getByRole("link", { name: "Preuzmi PDF", exact: true }).getAttribute("href");
        const pdf = await guest.request.get(new URL(path!, recipientUrl).href);
        expect(pdf.status()).toBe(200);
        const bytes = await pdf.body();
        expect(bytes.subarray(0, 5).toString()).toBe("%PDF-");
        await writeFile(info.outputPath("solo-report.pdf"), bytes);
      } finally {
        await guest.close();
      }

      const audit = await fixture.db.query(`
        select r.issued_by,
          (select array_agg(distinct i.entered_by) from public.visit_items i where i.visit_id=r.visit_id) as authors,
          (select array_agg(distinct a.author_id) from public.attachments a where a.visit_id=r.visit_id and a.state='verified') as photographers,
          (select count(*)::int from hvac_private.identity_events e where e.subject_id=r.id and e.event_type='report_issued' and e.actor_id=$2) as issues
        from public.report_revisions r where r.visit_id=$1
      `, [fixture.visitId, owner.id]);
      expect(audit.rows).toEqual([{ issued_by: owner.id, authors: [owner.id], photographers: [owner.id], issues: 1 }]);
    } finally {
      await context.setOffline(false);
      try {
        if (worker) {
          worker.auth.stopAutoRefresh();
          await worker.auth.signOut({ scope: "local" });
        }
        if (fixture) {
          try {
            const photos = await fixture.db.query("select id from public.attachments where visit_id=$1", [fixture.visitId]);
            for (const { id } of photos.rows) {
              await cloudinary.uploader.destroy(`hvac/${fixture.org}/${id}`, {
                ...cloudinarySettings(process.env), type: "authenticated", resource_type: "image",
              });
            }
          } finally {
            await fixture.dispose();
          }
        }
      } finally {
        await owner.dispose();
      }
    }
  });
}

test("a TIM technician cannot open review or issue their submitted visit", async ({ page, browser }, info) => {
  const owner = await createVerificationFixture();
  const technician = await createVerificationFixture();
  const staff = await browser.newContext({ baseURL: info.project.use.baseURL });
  let fixture: Awaited<ReturnType<typeof createReportFixture>> | undefined;
  try {
    await page.goto(`/auth/confirm?token_hash=${owner.tokenHash}&type=signup`);
    await page.goto("/onboarding?intent=business");
    await page.getByLabel("Naziv firme").fill("Fiktivni TIM M10.2");
    await page.getByLabel("Željeni plan").selectOption("tim");
    const org = await submitAndApproveWorkspaceFixture(page);
    await page.goto("/settings/team");
    await page.getByLabel("Email nove osobe").fill(technician.email);
    await page.getByRole("button", { name: "Napravi poziv", exact: true }).click();
    const link = await page.getByLabel("Link poziva").inputValue();
    const field = await staff.newPage();
    await field.goto(`/auth/confirm?token_hash=${technician.tokenHash}&type=signup`);
    await field.goto(link);
    await field.getByRole("button", { name: "Prihvati poziv", exact: true }).click();
    await expect(field).toHaveURL(/\/today$/);
    fixture = await createReportFixture({ organizationId: org, ownerId: owner.id, technicianId: technician.id, systemCount: 1 });
    await field.goto(`/visits/${fixture.visitId}`);
    await expect(field.getByText("Stanje: Predato kancelariji")).toBeVisible();
    await expect(field.getByRole("link", { name: "Pregledaj i izdaj izveštaj" })).toHaveCount(0);
    await field.goto(`/visits/${fixture.visitId}/review`);
    await expect(field.getByRole("heading", { name: "Stranica nije dostupna" })).toBeVisible();
    await fixture.db.query("begin");
    try {
      await fixture.db.query("set local role authenticated");
      await fixture.db.query("select set_config('request.jwt.claim.sub',$1,true)", [technician.id]);
      await expect(fixture.db.query("select public.issue_report($1,$2,$3,$4)", [org, fixture.visitId, randomUUID(), fixture.version])).rejects.toMatchObject({ code: "42501" });
    } finally {
      await fixture.db.query("rollback");
    }
  } finally {
    await staff.close();
    try {
      await fixture?.dispose();
    } finally {
      await owner.dispose();
      await technician.dispose();
    }
  }
});
