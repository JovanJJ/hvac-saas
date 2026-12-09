import { StaffPageHeading } from "@/components/ui/staff-page-heading";
import { OfflineDeviceStatus } from "@/features/offline/device-status";
import Link from "next/link";
import { requireWorkspace, isSoloOwner } from "@/features/workspaces/dal";
import { StaffPage } from "@/features/workspaces/staff-shell";
import { operationSnapshot } from "@/features/operations/dal";
import { VisitList } from "@/features/operations/visit-list";
async function TodayContent() {
  const data = await operationSnapshot();
  const context = await requireWorkspace();
  const solo = await isSoloOwner(context.workspace);
  const now = new Date();
  const visits = data.visits.filter(v => v.assigned && new Date(v.start).toLocaleDateString("en-CA", { timeZone: v.timeZone }) === now.toLocaleDateString("en-CA", { timeZone: v.timeZone }));
  return (
    <>
      <StaffPageHeading title="Danas" description="Vaše dodeljene posete. Pre polaska preuzmite posetu za rad bez interneta." action={<div className="flex flex-wrap gap-2">
        {solo && <>
          <Link href="/today/start" className="button primary">Započni posetu</Link>
          <Link href="/office" className="button secondary">Otvori kancelariju</Link>
        </>}
        <a href="/offline/v2/index.html" className="button secondary">Preuzete posete na ovom telefonu</a>
      </div>} />
      <p>Posete za danas: {visits.length}</p>
      <OfflineDeviceStatus
        userId={context.user.id}
        organizationId={context.workspace.organization.id}
      />
      <VisitList
        offlineScope={{
          userId: context.user.id,
          organizationId: context.workspace.organization.id,
        }}
        visits={visits}
        canEditAddress={context.workspace.role !== "technician"}
      />
    </>
  );
}
export default function Page() {
  return <StaffPage path="/today">{() => <TodayContent />}</StaffPage>;
}

export const metadata = { title: "Danas" };
