import Link from "next/link";
import { signOut } from "@/features/auth/actions";

export function OperatorNavigation() {
  return (
    <nav aria-label="Konzola operatera" className="mb-6 flex flex-wrap items-center gap-4 underline">
      <Link href="/operator">Zahtevi</Link>
      <Link href="/operator?view=history">Istorija odluka</Link>
      <Link href="/operator?view=directory">Pretraga</Link>
      <form action={signOut}>
        <button className="button secondary">Odjavi se</button>
      </form>
    </nav>
  );
}
