import Link from "next/link";
import { VisitList } from "@/features/operations/visit-list";
import { localInput, scheduleLink, shiftDate, type readFilters, type ScheduleVisit } from "./model";

export function ScheduleWeek({ visits, filters, today }: {
  visits: ScheduleVisit[];
  filters: ReturnType<typeof readFilters>;
  today: string;
}) {
  return (
    <section aria-label="Nedeljni raspored" className="grid min-w-0 grid-cols-1 gap-3">
      {Array.from({ length: 7 }, (_, index) => {
        const date = shiftDate(filters.from, index);
        const daily = visits.filter(visit => localInput(visit.start, visit.timeZone).slice(0, 10) === date);
        const label = new Date(`${date}T12:00:00Z`).toLocaleDateString("sr-Latn-RS", {
          timeZone: "UTC", weekday: "long", day: "numeric", month: "long", year: "numeric",
        });
        return (
          <section key={date} aria-label={label} className="card min-w-0 [padding:1rem]">
            <div className="flex flex-wrap items-baseline justify-between gap-x-6 gap-y-1">
              <h2 className="text-base font-semibold">
                <Link
                  href={scheduleLink({ ...filters, view: "day" }, date)}
                  aria-current={date === today ? "date" : undefined}
                >
                  <time dateTime={date} className="capitalize">{label}</time>
                </Link>
              </h2>
              <p>Broj poseta: {daily.length}</p>
            </div>
            {daily.length > 0 && (
              <details className="group mt-3">
                <summary className="button secondary cursor-pointer">
                  <span className="group-open:hidden">Pogledaj detalje</span>
                  <span className="hidden group-open:inline">Sakrij detalje</span>
                </summary>
                <VisitList visits={daily} manageSchedule />
              </details>
            )}
          </section>
        );
      })}
    </section>
  );
}
