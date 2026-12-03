"use client";

import { useActionState } from "react";
import { roleLabels } from "@/features/workspaces/validation";
import { searchDirectory } from "./actions";
import { dateLabel, enrollmentLabels, planLabel, type Entitlement } from "./model";

function Seats({ plan }: { plan: Entitlement | null }) {
  if (!plan) return null;
  return <p>{planLabel(plan.plan)} · {plan.used_seats} zauzetih, {plan.reserved_seats} rezervisanih, {plan.seat_limit} odobrenih mesta</p>;
}

export function OperatorDirectory() {
  const [result, search, pending] = useActionState(searchDirectory, {});
  return (
    <>
      <h1>Pretraga naloga i firmi</h1>
      <form action={search} className="card my-4 space-y-4">
        <label>Pretraži
          <select name="kind" defaultValue={result.kind ?? "accounts"}>
            <option value="accounts">Naloge</option>
            <option value="companies">Firme</option>
          </select>
        </label>
        <label>Imejl, naziv ili UUID
          <input name="search" defaultValue={result.search} maxLength={254} required />
        </label>
        <button className="button primary" disabled={pending}>Pretraži</button>
      </form>
      {result.error && <p role="alert">{result.error}</p>}
      {result.rows?.length === 0 && <p role="status">Nema rezultata.</p>}
      {result.rows?.map(row => (
        <article key={row.id} className="card my-4 break-words">
          <h2>{"email" in row ? row.email : row.name}</h2>
          <p>{row.id}</p>
          {"email" in row ? (
            <>
              <p>{row.email_confirmed_at ? `Potvrđen imejl · ${dateLabel(row.email_confirmed_at)}` : "Imejl nije potvrđen"}</p>
              <p>Registrovan · {dateLabel(row.created_at)}</p>
              {row.memberships.length === 0 && <p>Bez članstva</p>}
              {row.memberships.map(member => (
                <div key={member.organization_id} className="my-2">
                  <p>{member.company} · {roleLabels[member.role]} · {member.active ? "Aktivno" : "Opozvano"}</p>
                  <p>{member.organization_id}</p>
                  <Seats plan={member.entitlement} />
                </div>
              ))}
            </>
          ) : (
            <>
              <Seats plan={row.entitlement} />
              {row.memberships.map(member => (
                <p key={member.account_id}>{member.email} · {roleLabels[member.role]} · {member.active ? "Aktivno" : "Opozvano"}</p>
              ))}
            </>
          )}
          {row.enrollment && <p>Zahtev · {enrollmentLabels[row.enrollment.state]} · {planLabel(row.enrollment.requested_plan)} · {row.enrollment.id}</p>}
        </article>
      ))}
      {result.nextCursor && (
        <form action={search}>
          <input type="hidden" name="kind" value={result.kind} />
          <input type="hidden" name="search" value={result.search} />
          <input type="hidden" name="cursor" value={result.nextCursor} />
          <button className="button secondary" disabled={pending}>Sledeća stranica</button>
        </form>
      )}
    </>
  );
}
