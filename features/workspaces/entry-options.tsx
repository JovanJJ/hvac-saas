import Link from "next/link";

export const businessSetup = "/onboarding?intent=business";
export const joinTeam = "/onboarding?intent=team";

export function WorkspaceEntryOptions({ registration = false }: { registration?: boolean }) {
  const href = (destination: string) =>
    registration ? `/sign-up?next=${encodeURIComponent(destination)}` : destination;

  return (
    <nav aria-label="Način korišćenja aplikacije" className="my-5 flex flex-wrap gap-3">
      <Link className="button primary" href={href(businessSetup)}>Vodim svoj servis</Link>
      <Link className="button secondary" href={href(joinTeam)}>Pridružujem se timu</Link>
    </nav>
  );
}
