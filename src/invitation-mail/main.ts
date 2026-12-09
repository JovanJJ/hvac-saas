import { createHash } from "node:crypto";
import { setTimeout as delay } from "node:timers/promises";
import nodemailer from "nodemailer";
import pg from "pg";
import { configuredAppOrigin } from "../../lib/app-origin";
import { invitationSmtpSettings, visitDispatchEnabled } from "../../lib/invitation-mail/settings";
import { openInvitation } from "../../lib/invitation-mail/envelope";

type Delivery = { state: "accepted" | "failed" | "retry" | "unknown"; reference?: string };
type Claim = { id: string; lease: string };
type Dispatch = { email: string; company: string; visitId: string };
type Job = {
  organizationId: string;
  company: string;
  role: "coordinator" | "technician";
  email: string;
  envelope: string;
  digest: string;
  inviteExpiresAt: string;
};
const origin = configuredAppOrigin(process.env);
const { transport, from } = invitationSmtpSettings(origin);
const dispatchEnabled = visitDispatchEnabled(origin);
const connectionString = process.env.INVITATION_MAIL_DATABASE_URL;
if (!connectionString || !/^[a-f0-9]{64}$/i.test(process.env.INVITATION_MAIL_ENVELOPE_KEY ?? "")) {
  throw new Error("invalid_invitation_mail_configuration");
}

const relay = nodemailer.createTransport({
  ...transport,
  connectionTimeout: 8000,
  greetingTimeout: 8000,
  socketTimeout: 15000,
  disableFileAccess: true,
  disableUrlAccess: true,
  maxRecipients: 1,
});
const db = new pg.Client({ connectionString, connectionTimeoutMillis: 10000 });
let stopping = false;
for (const signal of ["SIGTERM", "SIGINT"] as const) process.once(signal, () => { stopping = true; });

async function send(job: Job, id: string): Promise<Delivery> {
  let token: string;
  try {
    token = openInvitation(job.envelope, `${job.organizationId}:${id}`);
    if (!/^[A-Za-z0-9_-]{43}$/.test(token) ||
        createHash("sha256").update(token).digest("hex") !== job.digest) return { state: "failed" };
  } catch {
    return { state: "failed" };
  }
  const expiry = new Intl.DateTimeFormat("sr-Latn-RS", {
    dateStyle: "long", timeStyle: "short", timeZone: "Europe/Belgrade",
  }).format(new Date(job.inviteExpiresAt));
  const role = job.role === "coordinator" ? "Koordinator" : "Tehničar";
  return deliver(
    job.email,
    `Poziv za pristup firmi ${job.company}`,
    `Pozvani ste da se pridružite firmi ${job.company}.\nUloga: ${role}\nPoziv važi do ${expiry} (Europe/Belgrade).\n\nOtvorite poziv i prijavite se ili registrujte ovom imejl adresom:\n${origin}/invite/${token}\n`,
  );
}

async function deliver(email: string, subject: string, text: string): Promise<Delivery> {
  try {
    const result = await relay.sendMail({ from, to: { name: "", address: email }, subject, text });
    return result.accepted.length === 1
      ? { state: "accepted", reference: result.messageId }
      : { state: "failed" };
  } catch (error) {
    const responseCode = (error as { responseCode?: number }).responseCode;
    if (responseCode && responseCode >= 400) {
      return { state: responseCode < 500 ? "retry" : "failed" };
    }
    return { state: "unknown" };
  }
}

async function processVisitDispatch() {
  const { rows: [row] } = await db.query<{ job: Claim | null }>("select hvac_mail.claim_visit_dispatch() as job");
  if (!row.job) return false;
  const { id, lease } = row.job;
  const { rows: [prepared] } = await db.query<{ job: Dispatch | null }>(
    "select hvac_mail.prepare_visit_dispatch($1,$2) as job", [id, lease],
  );
  if (prepared.job) {
    const { email, company, visitId } = prepared.job;
    const outcome = await deliver(email, "Dodeljena vam je servisna poseta",
      `Firma ${company} vam je dodelila servisnu posetu. Otvorite je uz prijavu:\n${origin}/visits/${visitId}\n`);
    const { rows: [finished] } = await db.query<{ state: string }>(
      "select hvac_mail.finish_visit_dispatch($1,$2,$3,$4) as state",
      [id, lease, outcome.state === "retry" ? "failed" : outcome.state, outcome.reference ?? null],
    );
    console.info(JSON.stringify({ visitDispatch: finished.state }));
  }
  return true;
}

async function main() {
  await db.connect();
  try {
    do {
      const { rows: [row] } = await db.query<{ job: Claim | null }>("select hvac_mail.claim_invitation() as job");
      if (row.job) {
        const { id, lease } = row.job;
        const { rows: [prepared] } = await db.query<{ job: Job | null }>(
          "select hvac_mail.prepare_invitation($1,$2) as job", [id, lease],
        );
        if (prepared.job) {
          const outcome = await send(prepared.job, id);
          const { rows: [finished] } = await db.query<{ state: string }>(
            "select hvac_mail.finish_invitation($1,$2,$3,$4) as state",
            [id, lease, outcome.state, outcome.reference ?? null],
          );
          console.info(JSON.stringify({ invitationMail: finished.state }));
        }
      } else if (!(dispatchEnabled && await processVisitDispatch()) && !process.argv.includes("--once")) {
        await delay(2000);
      }
    } while (!stopping && !process.argv.includes("--once"));
  } finally {
    await db.end();
    relay.close();
  }
}
main().catch(() => { console.error("Invitation mail worker stopped."); process.exitCode = 1; });
