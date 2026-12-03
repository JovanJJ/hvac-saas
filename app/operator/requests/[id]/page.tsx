import { Suspense } from "react";
import { notFound } from "next/navigation";
import { z } from "zod";
import { AuthLoading, AuthShell } from "@/features/auth/auth-screen";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { requireConsoleOperator } from "@/features/operator/dal";
import { OperatorDecisionForm } from "@/features/operator/forms";
import { OperatorNavigation } from "@/features/operator/navigation";
import { dateLabel, enrollmentLabels, planLabel } from "@/features/operator/model";

async function RequestDetail({ params }: PageProps<"/operator/requests/[id]">) {
  await requireConsoleOperator();
  const id = z.uuid().safeParse((await params).id);
  if (!id.success) notFound();
  const client = await createSupabaseServerClient();
  const { data, error } = await client.rpc("operator_console_requests", { view_name: "detail", request_id: id.data });
  if (error) return <><OperatorNavigation /><p role="status">Zahtev trenutno nije dostupan.</p></>;
  const request = data?.[0];
  if (!request) notFound();
  return (
    <>
      <OperatorNavigation />
      <h1 className="break-words">{request.name}</h1>
      <dl className="card my-4 break-words">
        <dt>Podnosilac</dt><dd>{request.applicant_email}</dd>
        <dt>Traženi plan</dt><dd>{planLabel(request.plan)}</dd>
        <dt>Vremenska zona</dt><dd>{request.time_zone}</dd>
        <dt>Status</dt><dd>{enrollmentLabels[request.state]}</dd>
        <dt>Podneto</dt><dd>{dateLabel(request.created_at)}</dd>
        {request.decided_at && <><dt>Odluka</dt><dd>{dateLabel(request.decided_at)} · {request.decided_by}</dd></>}
        {request.organization_id && <><dt>ID firme</dt><dd>{request.organization_id}</dd></>}
      </dl>
      {request.state === "pending" && <OperatorDecisionForm request={request} />}
    </>
  );
}

export default function Page(props: PageProps<"/operator/requests/[id]">) {
  return <AuthShell wide><Suspense fallback={<AuthLoading />}><RequestDetail {...props} /></Suspense></AuthShell>;
}
export const metadata = { title: "Zahtev za firmu" };
