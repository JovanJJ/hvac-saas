import { randomUUID } from "node:crypto";
import Link from "next/link";
import { AuthBoundary } from "@/features/auth/auth-screen";
import { accountWorkspaces, requireUser } from "@/features/auth/dal";
import { workspaceEnrollments } from "@/features/workspaces/dal";
import { WorkspaceEntryOptions } from "@/features/workspaces/entry-options";
import { WorkspaceForm } from "@/features/workspaces/forms";
import { WorkspaceChoice } from "@/features/workspaces/workspace-choice";

const labels = { pending: "Čeka odobrenje", approved: "Odobren", declined: "Odbijen" };

async function BusinessEnrollment() {
  const [requests, memberships] = await Promise.all([workspaceEnrollments(), accountWorkspaces()]);
  if (!requests) return <p role="status">Stanje zahteva trenutno nije dostupno. Osvežite stranicu.</p>;
  const pending = requests.some(request => request.state === "pending");
  return (
    <>
      <h1>Zahtev za radni prostor</h1>
      {requests.map(request => {
        const membership = memberships.find(item => item.organization.id === request.organization_id);
        return (
          <article className="card my-4 break-words" key={request.id}>
            <h2>{request.name}</h2>
            <p>{labels[request.state]} · {request.plan === "solo" ? "Solo" : "TIM"} · {request.time_zone}</p>
            {membership && <WorkspaceChoice id={membership.organization.id} name={membership.organization.display_name} next="" />}
          </article>
        );
      })}
      {pending ? (
        <>
          <p>Operater pregleda zahtev. U međuvremenu možete prihvatiti poziv druge firme.</p>
          <a href="/onboarding?intent=business" className="button secondary mt-4">Proveri stanje zahteva</a>
        </>
      ) : <WorkspaceForm operationId={randomUUID()} />}
    </>
  );
}

async function OnboardingContent({ searchParams }: PageProps<"/onboarding">) {
  await requireUser("/onboarding");
  const { intent } = await searchParams;
  return (
    <>
      {intent === "business" ? <BusinessEnrollment /> : intent === "team" ? (
        <>
          <h1>Pridružujem se timu</h1>
          <p>Zatražite link za poziv od vlasnika firme. Otvorite poziv i koristite imejl adresu na koju je upućen. Ako ste potvrdili adresu u drugom pregledaču, ponovo otvorite originalni link poziva.</p>
        </>
      ) : (
        <>
          <h1>Kako ćete koristiti Teren?</h1>
          <WorkspaceEntryOptions />
        </>
      )}
      {intent && <Link href="/onboarding" className="mt-5 block text-sm underline">Izaberite drugi način korišćenja</Link>}
      <Link href="/account" className="mt-5 block text-sm underline">Moj nalog</Link>
    </>
  );
}

export default function OnboardingPage(props: PageProps<"/onboarding">) {
  return <AuthBoundary><OnboardingContent {...props} /></AuthBoundary>;
}

export const metadata = { title: "Podešavanje firme" };
