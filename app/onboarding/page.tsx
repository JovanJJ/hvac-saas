import Link from "next/link";
import { AuthBoundary } from "@/features/auth/auth-screen";
import { requireUser } from "@/features/auth/dal";
import { onboardingOperation } from "@/features/workspaces/dal";
import { WorkspaceEntryOptions } from "@/features/workspaces/entry-options";
import { WorkspaceForm } from "@/features/workspaces/forms";

async function OnboardingContent({ searchParams }: PageProps<"/onboarding">) {
  await requireUser("/onboarding");
  const { intent } = await searchParams;

  return (
    <>
      <h1>{intent === "business" ? "Napravite radni prostor" : intent === "team" ? "Pridružujem se timu" : "Kako ćete koristiti Teren?"}</h1>
      {intent === "business" ? (
        <WorkspaceForm operationId={await onboardingOperation()} />
      ) : intent === "team" ? (
        <p>Zatražite link za poziv od vlasnika firme. Otvorite poziv i koristite imejl adresu na koju je upućen. Ako ste potvrdili adresu u drugom pregledaču, ponovo otvorite originalni link poziva.</p>
      ) : (
        <WorkspaceEntryOptions />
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
