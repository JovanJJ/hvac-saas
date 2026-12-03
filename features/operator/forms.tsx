"use client";

import { useActionState } from "react";
import { SelectField } from "@/components/ui/select-field";
import { decideEnrollment, startOperatorMfa, verifyOperatorMfa, type MfaSetup } from "./actions";

export function OperatorMfaForm({ factors }: { factors: { id: string; label: string }[] }) {
  const [setup, enroll, enrolling] = useActionState<MfaSetup>(startOperatorMfa, {});
  const [error, verify, verifying] = useActionState(verifyOperatorMfa, "");
  return (
    <>
      <h1>Potvrda prijave operatera</h1>
      {!factors.length && !setup.factorId && (
        <form action={enroll}>
          <p>Podesite verifikaciju pomoću aplikacije za autentifikaciju.</p>
          <button className="button primary" disabled={enrolling}>Podesi MFA</button>
          {setup.error && <p role="alert">{setup.error}</p>}
        </form>
      )}
      {setup.secret && (
        <p>Ručno dodajte ovaj ključ u aplikaciju za autentifikaciju kao vremenski kod: <code className="break-all">{setup.secret}</code></p>
      )}
      {(factors.length > 0 || setup.factorId) && (
        <form action={verify} className="space-y-4">
          {setup.factorId ? <input type="hidden" name="factorId" value={setup.factorId} /> : (
            <SelectField name="factorId" label="Autentifikator">
              {factors.map(factor => <option key={factor.id} value={factor.id}>{factor.label}</option>)}
            </SelectField>
          )}
          <label>Jednokratni kod
            <input name="code" inputMode="numeric" autoComplete="one-time-code" pattern="[0-9]{6}" maxLength={6} required />
          </label>
          <button className="button primary" disabled={verifying}>Potvrdi kod</button>
          {error && <p role="alert">{error}</p>}
        </form>
      )}
    </>
  );
}

export function OperatorDecisionForm({ request }: {
  request: { id: string; applicant_email: string; name: string; plan: "solo" | "tim" };
}) {
  const [error, action, pending] = useActionState(decideEnrollment, "");
  const planLabel = request.plan === "tim" ? "TIM" : "Solo";
  return (
    <form action={action} className="card my-5 space-y-4">
      <input type="hidden" name="id" value={request.id} />
      <input type="hidden" name="email" value={request.applicant_email} />
      <input type="hidden" name="name" value={request.name} />
      <input type="hidden" name="plan" value={request.plan} />
      <SelectField name="decision" label="Odluka" defaultValue="" required>
        <option value="" disabled>Izaberite odluku</option>
        <option value="approved">Odobri zahtev</option>
        <option value="declined">Odbij zahtev</option>
      </SelectField>
      <label className="flex items-start gap-2">
        <input name="confirmed" type="checkbox" value="yes" required className="mt-1 size-4 min-h-0 shrink-0" />
        <span className="break-words">Potvrđujem odluku za {request.applicant_email}, firmu {request.name} i plan {planLabel}.</span>
      </label>
      <button className="button primary" disabled={pending}>Sačuvaj odluku</button>
      {error && <p role="alert">{error}</p>}
    </form>
  );
}
