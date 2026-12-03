import { SchedulingContent } from "@/features/operations/pages";
import { StaffPage } from "@/features/workspaces/staff-shell";

export default function Page() {
  return (
    <StaffPage path="/today/start" roles={["owner"]}>
      {(context) => <SchedulingContent context={context} startNow />}
    </StaffPage>
  );
}

export const metadata = { title: "Započni posetu" };
