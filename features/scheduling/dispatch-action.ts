"use server";

import { z } from "zod";
import { requireWorkspace } from "@/features/workspaces/dal";
import { appOrigin } from "@/lib/supabase/config";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { visitDispatchEnabled } from "@/lib/invitation-mail/settings";
import type { MutationState } from "@/features/workspaces/types";

const dispatch = z.object({
  visitId: z.uuid(),
  operationId: z.uuid(),
  membershipId: z.uuid(),
}).strict();

export async function queueVisitDispatch(
  _previous: MutationState,
  form: FormData,
): Promise<MutationState> {
  const { workspace } = await requireWorkspace(["owner", "coordinator"]);
  const input = dispatch.safeParse(Object.fromEntries(
    [...form.entries()].filter(([name]) => !name.startsWith("$ACTION_")),
  ));
  if (!input.success || !visitDispatchEnabled(appOrigin())) {
    return { status: "error", message: "Izaberite dodeljenog člana tima i pokušajte ponovo." };
  }
  const { visitId, operationId, membershipId } = input.data;
  const client = await createSupabaseServerClient();
  const { error } = await client.rpc("queue_visit_dispatch", {
    p_organization_id: workspace.organization.id,
    p_visit_id: visitId,
    p_membership_id: membershipId,
    p_operation_id: operationId,
  });
  if (error) return {
    status: "error",
    message: error.message === "dispatch_cooldown"
      ? "Sačekajte minut pre sledećeg slanja."
      : "Link nije stavljen u red. Proverite plan, stanje posete i dodelu.",
  };
  return { status: "success", message: "Link za posetu je stavljen u red za slanje." };
}
