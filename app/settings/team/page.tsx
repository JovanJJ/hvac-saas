import { invitationMailMode } from "@/lib/invitation-mail/settings";
import { appOrigin } from "@/lib/supabase/config";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import {
  StaffPage,
  type StaffContext,
} from "@/features/workspaces/staff-shell";
import {
  newInvitation,
  ownerInvitations,
  ownerRoster,
  workspacePlan,
  workspaceSeats,
} from "@/features/workspaces/dal";
import {
  InvitationForm,
  MemberForm,
  RevokeInvitationForm,
  PromoteOwnerForm,
} from "@/features/workspaces/forms";
import type { StaffRole } from "@/lib/supabase/database.types";
import { roleLabels } from "@/features/workspaces/validation";
const deliveryLabels: Record<string, string> = {
  queued: "Čeka slanje",
  sending: "Slanje u toku",
  accepted: "SMTP server je prihvatio poruku",
  failed: "Slanje nije uspelo",
  unknown: "Ishod slanja nije poznat",
  expired: "Slanje je obustavljeno",
};

async function TeamContent({ context }: { context: StaffContext }) {
  const organizationId = context.workspace.organization.id;
  const plan = await workspacePlan(organizationId);
  if (plan?.plan !== "tim") return (
    <>
      <h1>Tim i pozivi</h1>
      <p>{plan?.plan === "solo" ? "Pozivi i upravljanje timom dostupni su uz TIM plan." : "Plan firme trenutno nije dostupan."}</p>
    </>
  );
  const mailEnabled = Boolean(invitationMailMode(appOrigin()));
  const client = await createSupabaseServerClient();
  const [members, invitations, seats, delivery] = await Promise.all([
    ownerRoster(organizationId),
    ownerInvitations(organizationId),
    workspaceSeats(organizationId),
    client.rpc("workspace_invitation_delivery", { p_organization_id: organizationId }),
  ]);
  const jobs = new Map(delivery.data?.map((job) => [job.invitation_id, job]));
  const newest = new Map([...invitations].reverse().map((invite) => [invite.email, invite.id]));
  return (
    <>
      <h1>Tim i pozivi</h1>
      <section className="card mt-6">
        <h2>Mesta u timu</h2>
        {seats ? (
          <dl>
            <dt>Aktivni članovi</dt><dd>{seats.active_count}</dd>
            <dt>Rezervisana mesta</dt><dd>{seats.reserved_count}</dd>
            <dt>Slobodna mesta</dt><dd>{seats.free_count} od {seats.seat_limit}</dd>
          </dl>
        ) : <p role="status">Broj mesta trenutno nije dostupan.</p>}
      </section>
      <section className="card mt-6">
        <h2>Pozovi novu osobu</h2>
        <p className="text-sm text-[#60716c]">
          Poziv važi sedam dana. Prosledite link osobi čiju adresu unesete.
        </p>
        <InvitationForm organizationId={organizationId} {...newInvitation()} mailEnabled={mailEnabled} />
      </section>
      <section className="mt-8">
        <h2>Članovi tima</h2>
        <div className="mt-4 grid gap-4">
          {members.map((member) => (
            <article key={member.membership_id} className="card">
              <h3 className="break-all">{member.email}</h3>
              <p>
                {roleLabels[member.role as StaffRole]} ·{" "}
                {member.active ? "Aktivno" : "Opozvano"}
              </p>
              <MemberForm organizationId={organizationId} member={member} />
              {member.active && member.role !== "owner" && <PromoteOwnerForm member={member} />}
            </article>
          ))}
        </div>
      </section>
      <section className="mt-8">
        <h2>Pozivi</h2>
        {delivery.error && <p role="status">Statusi slanja trenutno nisu dostupni.</p>}
        {jobs.size > 0 && (
          <form action="/settings/team" method="get">
            <button className="button secondary">Osveži statuse poziva</button>
          </form>
        )}
        {!invitations.length && <p className="mt-4">Još nema poziva.</p>}
        <div className="mt-4 grid gap-4">
          {invitations.map((invitation) => {
            const job = jobs.get(invitation.id);
            const superseded = newest.get(invitation.email) !== invitation.id;
            return (
            <article className="card" key={invitation.id}>
              <h3 className="break-all">{invitation.email}</h3>
              <p>
                {roleLabels[invitation.role as StaffRole]} ·{" "}
                {invitation.revoked_at
                  ? "Link opozvan"
                  : invitation.accepted_at
                    ? "Prihvaćen"
                    : invitation.expired
                      ? "Istekao"
                      : invitation.role === "owner"
                        ? "Stari poziv za vlasnika · zamenite poziv"
                        : "Čeka prihvatanje"}
              </p>
              <p className="text-sm">
                Važi do:{" "}
                {new Date(invitation.expires_at).toLocaleString("sr-Latn-RS", {
                  timeZone: context.workspace.organization.time_zone,
                })}
              </p>
              {job && (
                <div className="my-2">
                  <p>Isporuka imejla · {deliveryLabels[job.state]}{job.attempts > 0 ? ` · pokušaja: ${job.attempts}/3` : ""}</p>
                  {job.retry_at && <p>Sledeći pokušaj: {new Date(job.retry_at).toLocaleString("sr-Latn-RS", { timeZone: context.workspace.organization.time_zone })}</p>}
                  {job.state === "unknown" && <p>Proverite prijem pre zamene poziva. Novi link opoziva stari.</p>}
                </div>
              )}
              {!invitation.revoked_at && (
                <RevokeInvitationForm
                  organizationId={organizationId}
                  invitationId={invitation.id}
                />
              )}
              {!invitation.accepted_at && (
                <div className="mt-4 border-t border-[#dce4df] pt-4">
                  <InvitationForm
                    organizationId={organizationId}
                    email={invitation.email}
                    sourceId={invitation.id}
                    mailEnabled={mailEnabled}
                    superseded={superseded}
                    role={invitation.role === "coordinator" ? "coordinator" : "technician"}
                    {...newInvitation()}
                  />
                </div>
              )}
            </article>
          ); })}
        </div>
      </section>
    </>
  );
}
export default function TeamPage() {
  return (
    <StaffPage path="/settings/team" roles={["owner"]}>
      {(context) => <TeamContent context={context} />}
    </StaffPage>
  );
}

export const metadata = { title: "Tim i pozivi" };
