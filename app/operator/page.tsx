import { Suspense } from "react";
import Link from "next/link";
import { z } from "zod";
import { AuthLoading, AuthShell } from "@/features/auth/auth-screen";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { operatorAccess } from "@/features/operator/dal";
import { OperatorMfaForm } from "@/features/operator/forms";
import { OperatorDirectory } from "@/features/operator/directory";
import { OperatorNavigation } from "@/features/operator/navigation";
import { dateLabel, enrollmentLabels, planLabel } from "@/features/operator/model";
import { signOut } from "@/features/auth/actions";

async function Console({ searchParams }: PageProps<"/operator">) {
  const access = await operatorAccess();
  const client = await createSupabaseServerClient();
  if (access === "mfa_required") {
    const { data, error } = await client.auth.mfa.listFactors();
    return (
      <>
        {error ? <p role="status">Potvrda prijave trenutno nije dostupna.</p> : (
          <OperatorMfaForm factors={data.totp.map(f => ({ id: f.id, label: f.friendly_name || "Aplikacija za autentifikaciju" }))} />
        )}
        <form className="mt-5" action={signOut}><button className="button secondary">Odjavi se</button></form>
      </>
    );
  }
  const params = await searchParams;
  if (params.view === "directory") return <><OperatorNavigation /><OperatorDirectory /></>;
  const view = params.view === "history" ? "history" : "pending";
  const cursor = z.uuid().safeParse(params.after);
  const { data, error } = await client.rpc("operator_console_requests", {
    view_name: view, after_id: cursor.success ? cursor.data : undefined,
  });
  const rows = data?.slice(0, 25) ?? [];
  return (
    <>
      <OperatorNavigation />
      <h1>{view === "history" ? "Istorija odluka" : "Zahtevi za firmu"}</h1>
      {error ? <p role="status">Zahtevi trenutno nisu dostupni.</p> : !rows.length && <p>Nema zahteva za prikaz.</p>}
      {rows.map(row => (
        <article key={row.id} className="card my-4 break-words">
          <h2><Link href={`/operator/requests/${row.id}`}>{row.name}</Link></h2>
          <p>{row.applicant_email} · {planLabel(row.plan)} · {enrollmentLabels[row.state]}</p>
          <p>{dateLabel(row.decided_at ?? row.created_at)}</p>
        </article>
      ))}
      {data && data.length > rows.length && (
        <Link className="button secondary" href={`/operator?view=${view}&after=${rows.at(-1)?.id}`}>Sledeća stranica</Link>
      )}
    </>
  );
}

export default function Page(props: PageProps<"/operator">) {
  return <AuthShell wide><Suspense fallback={<AuthLoading />}><Console {...props} /></Suspense></AuthShell>;
}
export const metadata = { title: "Konzola operatera" };
