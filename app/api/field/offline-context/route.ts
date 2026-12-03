import { offlineContext, offlineHeaders } from "@/lib/offline/server";
import { createSupabaseServerClient } from "@/lib/supabase/server";
export async function GET() {
  const identity = await offlineContext();
  if (!identity)
    return Response.json(
      { error: "identity_unavailable" },
      { status: 401, headers: offlineHeaders },
    );
  const client = await createSupabaseServerClient();
  const checkedAt = Date.now();
  const { data: context, error } = await client.rpc(
    "offline_workspace_context",
    { p_organization_id: identity.organizationId },
  );
  if (error || !context)
    return Response.json(
      { error: "identity_unavailable" },
      { status: error?.code === "42501" ? 401 : 503, headers: offlineHeaders },
    );
  return Response.json(
    {
      identity: { ...identity, plan: context.plan, planVersion: context.planVersion },
      assignments: context.assignments,
      checkedAt,
    },
    { headers: offlineHeaders },
  );
}
