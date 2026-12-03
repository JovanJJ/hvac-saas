"use server";

import { redirect } from "next/navigation";
import { z } from "zod";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import type { DirectoryRow, DirectoryState } from "./model";
import { operatorAccess, requireConsoleOperator } from "./dal";

export type MfaSetup = { factorId?: string; secret?: string; error?: string };

export async function startOperatorMfa(): Promise<MfaSetup> {
  if (await operatorAccess() === "ready") redirect("/operator");
  const client = await createSupabaseServerClient({ writable: true });
  const { data: factors, error } = await client.auth.mfa.listFactors();
  if (error || factors.totp.length) return { error: "Osvežite stranicu i unesite kod iz aplikacije." };

  for (const factor of factors.all) {
    if (factor.factor_type === "totp" && factor.status === "unverified") {
      const result = await client.auth.mfa.unenroll({ factorId: factor.id });
      if (result.error) return { error: "Podešavanje nije uspelo. Pokušajte ponovo." };
    }
  }
  const result = await client.auth.mfa.enroll({ factorType: "totp", issuer: "Teren operater" });
  if (result.error) return { error: "Podešavanje nije uspelo. Pokušajte ponovo." };
  return { factorId: result.data.id, secret: result.data.totp.secret };
}

const mfaSchema = z.object({ factorId: z.uuid(), code: z.string().trim().regex(/^\d{6}$/) });
export async function verifyOperatorMfa(_previous: string, form: FormData): Promise<string> {
  if (await operatorAccess() === "ready") redirect("/operator");
  const input = mfaSchema.safeParse(Object.fromEntries(form));
  if (!input.success) return "Unesite šestocifreni kod.";
  const client = await createSupabaseServerClient({ writable: true });
  const { error } = await client.auth.mfa.challengeAndVerify(input.data);
  if (error) return "Kod nije potvrđen. Proverite kod i pokušajte ponovo.";
  redirect("/operator");
}

const decisionSchema = z.object({
  id: z.uuid(),
  decision: z.enum(["approved", "declined"]),
  confirmed: z.literal("yes"),
  email: z.string().min(1).max(254),
  name: z.string().min(1).max(120),
  plan: z.enum(["solo", "tim"]),
});

export async function decideEnrollment(_previous: string, form: FormData): Promise<string> {
  await requireConsoleOperator();
  const input = decisionSchema.safeParse(Object.fromEntries(form));
  if (!input.success) return "Izaberite odluku i potvrdite podatke zahteva.";
  const { id, decision, email, name, plan } = input.data;
  const client = await createSupabaseServerClient();
  const { error } = await client.rpc("operator_console_decide", {
    request_id: id, decision, confirmation: true,
    applicant_email: email, company_name: name, requested_plan: plan,
  });
  if (error?.code === "PT409") return "Zahtev je promenjen ili je odluka već doneta. Osvežite stranicu.";
  if (error) return "Odluka nije sačuvana. Proverite pristup i pokušajte ponovo.";
  redirect(`/operator/requests/${id}`);
}

const searchSchema = z.object({
  kind: z.enum(["accounts", "companies"]),
  search: z.string().trim().min(1).max(254),
  cursor: z.uuid().optional(),
});

export async function searchDirectory(_previous: DirectoryState, form: FormData): Promise<DirectoryState> {
  await requireConsoleOperator();
  const input = searchSchema.safeParse(Object.fromEntries(form));
  if (!input.success || (input.data.kind === "companies" && input.data.search.length > 120))
    return { error: "Proverite kriterijum pretrage." };
  const { kind, search, cursor } = input.data;
  const client = await createSupabaseServerClient();
  const { data, error } = await client.rpc("operator_console_directory", { kind, search, after_id: cursor });
  if (error || !Array.isArray(data)) return { error: "Pretraga trenutno nije dostupna." };
  const rows = (data as DirectoryRow[]).slice(0, 25);
  return { kind, search, rows, nextCursor: data.length > rows.length ? rows.at(-1)?.id : undefined };
}
