import { expect, test } from "@playwright/test";
import { randomBytes, randomUUID } from "node:crypto";
import { execFile } from "node:child_process";
import { createServer } from "node:net";
import { once } from "node:events";
import { promisify } from "node:util";
import pg from "pg";
import { createVerificationFixture, submitAndApproveWorkspaceFixture } from "./auth-fixtures";

const execute = promisify(execFile);

async function smtpFailure(response: "451" | "550" | "timeout", run: (port: number) => Promise<string>) {
  const relay = createServer((socket) => {
    socket.write("220 Local test relay\r\n");
    socket.on("error", () => {});
    socket.on("data", (bytes) => {
      const command = bytes.toString().trim();
      if (/^EHLO|^HELO/.test(command)) socket.write("250 Local test relay\r\n");
      else if (response !== "timeout") socket.write(`${response} Test rejection\r\n`);
      else if (/^(MAIL FROM:|RCPT TO:)/.test(command)) socket.write("250 Accepted envelope\r\n");
      else if (command === "DATA") socket.write("354 Send message\r\n");
      // After DATA, withhold the final acknowledgement even after receiving the body.
    });
  });
  relay.listen(0, "127.0.0.1");
  await once(relay, "listening");
  try {
    const address = relay.address();
    if (!address || typeof address === "string") throw new Error("SMTP relay did not start");
    return await run(address.port);
  } finally {
    relay.close();
  }
}
test.skip(process.env.INVITATION_MAIL_MODE !== "local", "Local invitation inbox and envelope key required.");

test("the restricted sender delivers to existing and newly confirmed invitees", async ({ page, browser, request, baseURL }) => {
  test.setTimeout(120_000);
  const users = await Promise.all([createVerificationFixture(), createVerificationFixture(), createVerificationFixture()]);
  const [owner, existing, fresh] = users;
  const db = new pg.Client({ connectionString: process.env.DATABASE_URL });
  await db.connect();
  const workerRole = "invite_test_" + randomUUID().replaceAll("-", "");
  const password = randomBytes(24).toString("hex");
  const connection = new URL(process.env.DATABASE_URL!);
  const suffix = connection.username.includes(".") ? connection.username.slice(connection.username.indexOf(".")) : "";
  connection.username = workerRole + suffix;
  connection.password = password;
  const recipients = await browser.newContext({ baseURL });
  try {
    await db.query(`create role ${pg.escapeIdentifier(workerRole)} login password ${pg.escapeLiteral(password)} in role hvac_invitation_sender`);
    await db.query("update auth.users set email_confirmed_at=now() where id=$1", [existing.id]);
    await page.goto(`/auth/confirm?token_hash=${owner.tokenHash}&type=signup`);
    await page.goto("/onboarding?intent=business");
    await page.getByLabel("Naziv firme").fill("Fiktivni servis M12.1");
    await page.getByLabel("Željeni plan").selectOption("tim");
    const org = await submitAndApproveWorkspaceFixture(page);

    const runSender = async (port = 2525) => {
      const output = await execute(process.execPath, ["--import", "tsx", "src/invitation-mail/main.ts", "--once"], {
        env: {
          ...process.env,
          APP_URL: baseURL,
          INVITATION_MAIL_DATABASE_URL: connection.href,
          INVITATION_SMTP_PORT: String(port),
        },
      }).catch(() => { throw new Error("The restricted local mail worker failed."); });
      return output.stdout;
    };
    for (const user of [existing, fresh]) {
      await page.goto("/settings/team");
      const form = page.locator("form").filter({ has: page.getByRole("button", { name: "Pošalji imejlom", exact: true }) });
      await form.getByLabel("Email nove osobe").fill(user.email);
      let invitationId = await form.locator('input[name="operationId"]').inputValue();
      let token = await form.locator('input[name="token"]').inputValue();
      await form.getByRole("button", { name: "Pošalji imejlom", exact: true }).click();
      await expect(page.getByText("Poziv je stavljen u red za slanje.")).toBeVisible();
      const { rows: [job] } = await db.query(
        "select i.token_hash,m.envelope,m.state from hvac_private.invitation_mail m join hvac_private.invitations i on i.id=m.invitation_id where m.invitation_id=$1", [invitationId],
      );
      expect(job.state).toBe("queued");
      expect(job.envelope).not.toContain(token);
      await db.query("begin");
      try {
        await db.query("set local role authenticated");
        await db.query("select set_config('request.jwt.claim.sub',$1,true)", [owner.id]);
        await db.query("select public.create_emailed_invitation($1,$2,$3,'technician',$4,$5)", [org, invitationId, user.email, job.token_hash, job.envelope]);
        await db.query("commit");
      } catch (error) {
        await db.query("rollback");
        throw error;
      }
      const worker = new pg.Client({ connectionString: connection.href });
      await worker.connect();
      try {
        await expect(worker.query("select * from hvac_private.invitation_mail")).rejects.toMatchObject({ code: "42501" });
      } finally {
        await worker.end();
      }
      if (user === existing) {
        const state = async () => (await db.query(
          "select state,attempts,envelope from hvac_private.invitation_mail where invitation_id=$1", [invitationId],
        )).rows[0];
        const firstToken = token;
        for (let attempt = 1; attempt <= 3; attempt++) {
          expect(await smtpFailure("451", runSender)).toContain(attempt === 3 ? '"failed"' : '"queued"');
          const jobState = await state();
          expect(jobState.attempts).toBe(attempt);
          if (attempt < 3) {
            expect(jobState.envelope).toBeTruthy();
            expect(await runSender()).toBe("");
            await db.query("update hvac_private.invitation_mail set available_at=now() where invitation_id=$1", [invitationId]);
          } else expect(jobState.envelope).toBeNull();
        }
        const card = page.getByRole("article").filter({ has: page.getByRole("heading", { name: user.email, exact: true }) });
        await page.reload();
        await expect(card.getByText(/Slanje nije uspelo/)).toBeVisible();
        const replace = card.getByRole("button", { name: "Zameni i pošalji imejlom" });
        await replace.click();
        await expect(card.getByText(/Sačekajte minut/)).toBeVisible();
        const clearCooldown = () => db.query("update hvac_private.invitation_mail set created_at=now()-interval '2 minutes' where invitation_id=$1", [invitationId]);
        await clearCooldown();
        let replacementId = await card.locator('input[name="operationId"]').inputValue();
        let replacementToken = await card.locator('input[name="token"]').inputValue();
        await replace.click();
        await expect(card.getByLabel("Link poziva")).toHaveValue(`${baseURL}/invite/${replacementToken}`);
        invitationId = replacementId;
        token = replacementToken;
        await expect.poll(async () => (await request.get(`/invite/${firstToken}`)).text()).toContain("Poziv nije dostupan");
        expect(await smtpFailure("550", runSender)).toContain('"failed"');
        expect(await state()).toEqual({ state: "failed", attempts: 1, envelope: null });
        await clearCooldown();
        const currentCard = page.getByRole("article").filter({ has: page.getByRole("heading", { name: user.email, exact: true }) })
          .filter({ has: page.getByRole("button", { name: "Zameni i pošalji imejlom" }) });
        replacementId = await currentCard.locator('input[name="operationId"]').inputValue();
        replacementToken = await currentCard.locator('input[name="token"]').inputValue();
        await currentCard.getByRole("button", { name: "Zameni i pošalji imejlom" }).click();
        invitationId = replacementId;
        token = replacementToken;
        await expect.poll(async () => (await state())?.state).toBe("queued");
        expect(await smtpFailure("timeout", runSender)).toContain('"unknown"');
        expect(await state()).toEqual({ state: "unknown", attempts: 1, envelope: null });
        expect(await runSender()).toBe("");
        await clearCooldown();
        replacementId = await currentCard.locator('input[name="operationId"]').inputValue();
        replacementToken = await currentCard.locator('input[name="token"]').inputValue();
        await currentCard.getByRole("button", { name: "Zameni i pošalji imejlom" }).click();
        await expect(page.getByText("Poziv je stavljen u red za slanje.").last()).toBeVisible();
        invitationId = replacementId;
        token = replacementToken;
        await expect.poll(async () => (await state())?.state).toBe("queued");
      }
      expect(await runSender()).toContain('"accepted"');

      const inbox = "http://127.0.0.1:9001/api/v1/mailbox/" + user.email.split("@")[0];
      await expect.poll(async () => (await (await request.get(inbox)).json()).length).toBe(1);
      const [entry] = await (await request.get(inbox)).json();
      const message = await (await request.get(`${inbox}/${entry.id}`)).json();
      expect(message.subject).toContain("Fiktivni servis M12.1");
      expect(message.body.text).toContain("Uloga: Tehničar");
      expect(message.body.text).toContain("Poziv važi do");
      const url = message.body.text.match(/https?:\/\/[^\s]+\/invite\/[A-Za-z0-9_-]{43}/)?.[0];
      expect(url === `${baseURL}/invite/${token}`).toBe(true);
      expect((await request.get(url!)).ok()).toBe(true);
      expect((await request.get(url!)).ok()).toBe(true);
      const { rows: [delivery] } = await db.query(
        "select i.accepted_at,m.state,m.envelope from hvac_private.invitation_mail m join hvac_private.invitations i on i.id=m.invitation_id where m.invitation_id=$1",
        [invitationId],
      );
      expect(delivery).toEqual({ accepted_at: null, state: "accepted", envelope: null });
      await page.goto("/settings/team");
      await expect(page.getByText(/SMTP server je prihvatio poruku/).last()).toBeVisible();
      await page.goto(url!);
      await page.getByRole("button", { name: "Prihvati poziv", exact: true }).click();
      await expect(page.getByText(/Email naloga ne odgovara pozivu/)).toBeVisible();
      const recipient = await recipients.newPage();
      await recipients.clearCookies();
      if (user === existing) {
        await recipient.goto("/sign-in");
        await recipient.getByLabel("Email adresa").fill(user.email);
        await recipient.getByLabel("Lozinka", { exact: true }).fill(user.password);
        await recipient.getByRole("button", { name: "Prijavi se", exact: true }).click();
        await expect(recipient).toHaveURL(/\/(onboarding|account)$/);
      } else {
        await recipient.goto(`/auth/confirm?token_hash=${user.tokenHash}&type=signup`);
        await expect(recipient).toHaveURL(/\/account$/);
      }
      await recipient.goto(url!);
      await recipient.getByRole("button", { name: "Prihvati poziv", exact: true }).click();
      await expect(recipient).toHaveURL(/\/today$/);
      const { rows: [membership] } = await db.query(
        "select role,active from public.memberships where organization_id=$1 and user_id=$2", [org, user.id],
      );
      expect(membership).toEqual({ role: "technician", active: true });
      await recipient.close();
    }

    const ownerCommand = async (sql: string, params: unknown[]) => {
      await db.query("begin");
      try {
        await db.query("set local role authenticated");
        await db.query("select set_config('request.jwt.claim.sub',$1,true)", [owner.id]);
        const result = await db.query(sql, params);
        await db.query("commit");
        return result;
      } catch (error) {
        await db.query("rollback");
        throw error;
      }
    };
    const sendSql = "select public.create_emailed_invitation($1,$2,$3,'technician',$4,$5)";
    const replacements = [randomUUID(), randomUUID(), randomUUID()];
    const address = [`full-${randomUUID()}@hvac.example.invalid`, `full-${randomUUID()}@hvac.example.invalid`];
    const digest = () => randomBytes(32).toString("hex");
    const envelope = "a".repeat(96);
    for (const [index, email] of address.entries()) {
      await ownerCommand(sendSql, [org, replacements[index], email, digest(), envelope]);
    }
    await expect(ownerCommand(sendSql, [org, randomUUID(), `extra-${randomUUID()}@hvac.example.invalid`, digest(), envelope]))
      .rejects.toMatchObject({ message: "workspace_capacity_reached" });
    await db.query("update hvac_private.invitation_mail set created_at=now()-interval '2 minutes' where invitation_id=$1", [replacements[0]]);
    await ownerCommand("select public.replace_team_invitation($1,$2,$3,'technician',$4,$5)",
      [org, replacements[0], replacements[2], digest(), envelope]);

    const limited = new pg.Client({ connectionString: connection.href });
    await limited.connect();
    try {
      const { rows: [claim] } = await limited.query("select hvac_mail.claim_invitation() as job");
      expect(claim.job.id).toBe(replacements[1]);
      await ownerCommand("select public.revoke_workspace_invitation($1,$2)", [org, replacements[1]]);
      const { rows: [preparation] } = await limited.query("select hvac_mail.prepare_invitation($1,$2) as job", [claim.job.id, claim.job.lease]);
      expect(preparation.job).toBeNull();
      await db.query("update hvac_private.invitations set expires_at=now()-interval '1 second' where id=$1", [replacements[2]]);
      expect(await runSender()).toBe("");
      const { rows } = await db.query(
        "select state,envelope from hvac_private.invitation_mail where invitation_id=any($1::uuid[])", [replacements],
      );
      expect(rows).toEqual(Array.from({ length: 3 }, () => ({ state: "expired", envelope: null })));
      const consumedId = randomUUID();
      await ownerCommand(sendSql, [org, consumedId, `consumed-${randomUUID()}@hvac.example.invalid`, digest(), envelope]);
      await db.query("update hvac_private.invitations set accepted_at=now(),accepted_by=$2 where id=$1", [consumedId, existing.id]);
      expect(await runSender()).toBe("");
      const consumed = await db.query("select state,envelope from hvac_private.invitation_mail where invitation_id=$1", [consumedId]);
      expect(consumed.rows[0]).toEqual({ state: "expired", envelope: null });
    } finally {
      await limited.end();
    }
  } finally {
    await recipients.close();
    await db.query(`drop role if exists ${pg.escapeIdentifier(workerRole)}`);
    await db.end();
    for (const user of users) await user.dispose();
  }
});
