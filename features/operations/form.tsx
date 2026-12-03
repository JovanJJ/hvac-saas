"use client";
import { useActionState, useState } from "react";
import { FormField } from "@/components/ui/form-field";
import { SelectField } from "@/components/ui/select-field";
import { ScheduleFields } from "./schedule-fields";
import { activeRegister } from "./active-register";
import { saveOperation } from "./actions";
import type { Snapshot } from "./types";
function localMinute(timestamp: number, timeZone: string) {
  return new Intl.DateTimeFormat("sv-SE", {
    timeZone,
    dateStyle: "short",
    timeStyle: "short",
  }).format(timestamp).replace(" ", "T");
}

export function OperationForm({
  kind,
  operationId,
  snapshot: sourceSnapshot,
  members = [],
  initialSiteId,
  initialCustomerId,
  autoAssigned,
  startAt,
}: {
  kind: "customer" | "site" | "system" | "visit";
  operationId: string;
  snapshot: Snapshot;
  autoAssigned?: boolean;
  startAt?: number;
  initialSiteId?: string;
  initialCustomerId?: string;
  members?: { membership_id: string; email: string; active: boolean }[];
}) {
  const snapshot = activeRegister(sourceSnapshot);
  const sites = kind === "visit"
    ? snapshot.sites.filter((row) => snapshot.systems.some((system) => system.site_id === row.id))
    : snapshot.sites;
  const [state, action, pending] = useActionState(saveOperation, {});
  const [site, setSite] = useState(
    sites.find((row) => row.id === initialSiteId)?.id ??
      sites[0]?.id ??
      "",
  );
  const [draft, setDraft] = useState<Record<string, string>>({});
  const [checks, setChecks] = useState<Record<string, boolean>>({});
  const selected = snapshot.sites.find((row) => row.id === site);
  const zone = selected?.time_zone;
  const start = startAt !== undefined && zone ? localMinute(startAt, zone) : "";
  let end = startAt !== undefined && zone ? localMinute(startAt + 3_600_000, zone) : "";
  // Across a fall-back transition, keep the editable end later on the site clock.
  if (startAt !== undefined && zone && end <= start) {
    end = localMinute(startAt + 7_200_000, zone);
  }
  const fields =
    kind === "customer"
      ? [
          ["name", "Naziv klijenta"],
          ["contact", "Kontakt"],
        ]
      : kind === "site"
        ? [
            ["code", "Oznaka lokacije"],
            ["name", "Naziv lokacije"],
            ["address", "Adresa"],
            ["timeZone", "Vremenska zona"],
            ["accessNote", "Interne napomene za pristup"],
            ["contact", "Kontakt lokacije"],
          ]
        : kind === "system"
          ? [
              ["code", "Oznaka sistema"],
              ["room", "Prostorija"],
              ["model", "Model"],
              ["serial", "Serijski broj"],
              ["manufacturer", "Proizvođač"],
              ["systemType", "Vrsta sistema"],
            ]
          : [];
  return (
    <form
      action={action}
      onReset={(event) => event.preventDefault()}
      className="card space-y-4"
    >
      <input type="hidden" name="operationId" value={operationId} />
      <input type="hidden" name="kind" value={kind} />
      {startAt !== undefined && <input type="hidden" name="startNow" value="yes" />}
      {kind === "site" && (
        <SelectField
          label="Klijent"
          name="customerId"
          required
          value={
            draft.customerId ??
            snapshot.customers.find((c) => c.id === initialCustomerId)?.id ??
            snapshot.customers[0]?.id ??
            ""
          }
          onChange={(e) => setDraft({ ...draft, customerId: e.target.value })}
        >
          {snapshot.customers.map((row) => (
            <option key={row.id} value={row.id}>
              {row.name}
            </option>
          ))}
        </SelectField>
      )}
      {(kind === "system" || kind === "visit") && (
        <SelectField
          label="Lokacija"
          name="siteId"
          value={site}
          onChange={(event) => setSite(event.target.value)}
          required
        >
          {sites.map((row) => (
            <option key={row.id} value={row.id}>
              {row.code} · {row.name}
            </option>
          ))}
        </SelectField>
      )}
      <div className="grid min-w-0 gap-5 md:grid-cols-2">{fields.map(([name, label]) => (
        <FormField
          key={name}
          name={name}
          id={name}
          label={label}
          value={draft[name] ?? (name === "timeZone" ? "Europe/Belgrade" : "")}
          onChange={(e) => setDraft({ ...draft, [name]: e.target.value })}
          maxLength={name === "accessNote" ? 2000 : 120}
          required={
            ![
              "contact",
              "accessNote",
              "model",
              "serial",
              "manufacturer",
              "systemType",
            ].includes(name)
          }
        />
      ))}</div>
      {kind === "visit" && (
        <>
          <p>
            Vremenska zona lokacije: <strong>{selected?.time_zone}</strong>
          </p>
          <SelectField
            label="Vrsta posete"
            name="visitType"
            value={draft.visitType ?? "maintenance"}
            onChange={(e) => setDraft({ ...draft, visitType: e.target.value })}
          >
            <option value="maintenance">Održavanje</option>
            <option value="repair">Popravka</option>
            <option value="installation">Ugradnja</option>
          </SelectField>
          <fieldset key={site}>
            <legend>Sistemi za posetu</legend>
            {snapshot.systems
              .filter((row) => row.site_id === site)
              .map((row) => (
                <label key={row.id} className="flex items-center gap-3">
                  <input
                    className="w-5"
                    type="checkbox"
                    name="systems"
                    value={row.id}
                    defaultChecked={checks[row.id] ?? false}
                    onChange={(e) =>
                      setChecks({ ...checks, [row.id]: e.target.checked })
                    }
                  />
                  {row.code} · {row.room}
                </label>
              ))}
          </fieldset>
          {startAt !== undefined && <input type="hidden" name="timeZone" value={zone} />}
          <ScheduleFields
            key={startAt === undefined ? undefined : `schedule:${site}`}
            autoAssigned={autoAssigned}
            start={start}
            end={end}
            members={members
              .filter((m) => m.active)
              .map((m) => ({ id: m.membership_id, label: m.email }))}
          />
        </>
      )}
      {state.message && (
        <p role={state.success ? "status" : "alert"}>{state.message}</p>
      )}
      <button
        type="submit"
        className="button primary"
        disabled={pending || state.success}
      >
        {pending ? "Čuvanje…" : startAt === undefined ? "Sačuvaj" : "Započni posetu"}
      </button>
      {state.success && <p>Za sledeći unos osvežite stranicu.</p>}
    </form>
  );
}
