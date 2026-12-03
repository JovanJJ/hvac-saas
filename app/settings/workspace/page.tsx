import { workspacePlan } from "@/features/workspaces/dal";
import { StaffPage } from "@/features/workspaces/staff-shell";
import { WorkspaceForm } from "@/features/workspaces/forms";
export default function WorkspaceSettingsPage() {
  return (
    <StaffPage path="/settings/workspace" roles={["owner"]}>
      {async ({ workspace }) => {
        const plan = await workspacePlan(workspace.organization.id);

        return (
          <>
            <h1>Podaci firme</h1>
            <section className="card mt-6">
              <h2>Plan firme</h2>
              {!plan ? (
                <p role="status">Plan firme trenutno nije dostupan.</p>
              ) : (
                <dl>
                  <dt>Plan</dt>
                  <dd>{plan.plan === "solo" ? "Solo" : "TIM"}</dd>
                  <dt>Odobren broj mesta</dt>
                  <dd>{plan.seat_limit}</dd>
                </dl>
              )}
            </section>
            <section className="card mt-6">
              <WorkspaceForm workspace={workspace.organization} />
            </section>
          </>
        );
      }}
    </StaffPage>
  );
}

export const metadata = { title: "Podaci firme" };
