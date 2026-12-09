"use server";

import { revalidatePath } from "next/cache";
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
  sourceId: z.uuid().optional(),
  confirmUnknown: z.literal("yes").optional(),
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
  const { visitId, operationId, membershipId, sourceId, confirmUnknown } = input.data;
  const client = await createSupabaseServerClient();
  const args = {
    p_organization_id: workspace.organization.id,
    p_visit_id: visitId,
    p_membership_id: membershipId,
    p_operation_id: operationId,
  };
  const { error } = sourceId
    ? await client.rpc("retry_visit_dispatch", {
        ...args,
        p_source_id: sourceId,
        p_confirm_unknown: confirmUnknown === "yes",
      })
    : await client.rpc("queue_visit_dispatch", args);
  if (error) {
    const messages: Record<string, string> = {
      dispatch_cooldown: "Sačekajte minut pre sledećeg slanja.",
      dispatch_use_existing_status: "Proverite postojeći status slanja za ovog člana.",
      dispatch_confirmation_required: "Potvrdite da želite novo slanje posle nepoznatog ishoda.",
      dispatch_retry_unavailable: "Ponovni pokušaj više nije dostupan. Osvežite status slanja.",
    };
    return {
      status: "error",
      message: messages[error.message] ?? "Link nije stavljen u red. Proverite plan, stanje posete i dodelu.",
    };
  }
  revalidatePath(`/schedule/${visitId}`);
  return { status: "success", message: "Link za posetu je stavljen u red za slanje." };
}
