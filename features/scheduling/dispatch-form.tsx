"use client";

import { useActionState } from "react";
import { SelectField } from "@/components/ui/select-field";
import { Feedback } from "@/features/workspaces/forms";
import { initialMutationState } from "@/features/workspaces/types";
import { queueVisitDispatch } from "./dispatch-action";

export function VisitDispatchForm({
  visitId,
  operationId,
  recipients,
}: {
  visitId: string;
  operationId: string;
  recipients: { membership_id: string; email: string }[];
}) {
  const [state, action, pending] = useActionState(queueVisitDispatch, initialMutationState);
  return (
    <form action={action} className="card my-5 space-y-3" aria-label="Slanje linka za posetu">
      <h2>Slanje linka za posetu</h2>
      <input type="hidden" name="visitId" value={visitId} />
      <input type="hidden" name="operationId" value={operationId} />
      <SelectField label="Primalac linka" name="membershipId" required defaultValue="">
        <option value="" disabled>Izaberite dodeljenog člana</option>
        {recipients.map((member) => (
          <option key={member.membership_id} value={member.membership_id}>{member.email}</option>
        ))}
      </SelectField>
      <Feedback state={state} />
      <button type="submit" className="button primary" disabled={pending || state.status === "success"}>
        {pending ? "Slanje u red…" : "Pošalji link za posetu"}
      </button>
    </form>
  );
}


export function RetryVisitDispatchForm({
  visitId,
  operationId,
  membershipId,
  sourceId,
  uncertain,
}: {
  visitId: string;
  operationId: string;
  membershipId: string;
  sourceId: string;
  uncertain: boolean;
}) {
  const [state, action, pending] = useActionState(queueVisitDispatch, initialMutationState);
  return (
    <form action={action} className="space-y-2">
      <input type="hidden" name="visitId" value={visitId} />
      <input type="hidden" name="operationId" value={operationId} />
      <input type="hidden" name="membershipId" value={membershipId} />
      <input type="hidden" name="sourceId" value={sourceId} />
      {uncertain && (
        <label className="flex items-start gap-2">
          <input className="w-auto" type="checkbox" name="confirmUnknown" value="yes" required />
          <span>Proverio/la sam prijem i želim da ponovo pošaljem link.</span>
        </label>
      )}
      <Feedback state={state} />
      <button className="button secondary" disabled={pending || state.status === "success"}>
        {pending ? "Slanje u red…" : "Pokušaj ponovo"}
      </button>
    </form>
  );
}
