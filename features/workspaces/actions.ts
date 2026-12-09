"use server";
import { invitationMailMode } from "@/lib/invitation-mail/settings";
import { sealInvitation } from "@/lib/invitation-mail/envelope";
import { rotateOfflineEpoch } from "@/lib/offline/server";
import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { revalidatePath } from "next/cache";
import { authCookieOptions, appOrigin } from "@/lib/supabase/config";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { accountWorkspaces, requireUser } from "@/features/auth/dal";
import { safeDestination } from "@/features/auth/validation";
import {
  hashInvitation,
  landingPath,
  requireWorkspace,
  workspaceCookie,
  workspaceHome,
} from "./dal";
import {
  idSchema,
  inviteSchema,
  memberSchema,
  tokenSchema,
  updateWorkspaceSchema,
  enrollmentSchema,
} from "./validation";
import type { MutationState } from "./types";

const fail = (
  message = "Promena nije sačuvana. Osvežite stranicu i pokušajte ponovo.",
): MutationState => ({ status: "error", message });
function databaseFailure(error: {
  code?: string;
  message?: string;
}): MutationState {
  if (error.message === "tim_plan_required")
    return fail("Pozivi i upravljanje timom dostupni su uz TIM plan.");
  if (error.message === "invitation_mail_cooldown")
    return fail("Sačekajte minut od poslednjeg slanja na ovu adresu ili napravite link za kopiranje.");
  if (error.message === "workspace_capacity_reached")
    return fail("Nema slobodnih mesta. Proverite aktivne članove i rezervisane pozive.");
  if (error.message === "explicit_owner_promotion_required")
    return fail("Za dodelu vlasništva koristite posebnu potvrdu.");
  if (error.message === "last_active_owner")
    return fail("Radni prostor mora imati najmanje jednog aktivnog vlasnika.");
  if (error.message === "invitation_email_mismatch")
    return fail(
      "Email naloga ne odgovara pozivu. Prijavite se pozvanom adresom.",
    );
  if (error.message === "invitation_unavailable")
    return fail(
      "Poziv je istekao, opozvan ili više nije dostupan. Zatražite novi poziv.",
    );
  if (error.code === "42501") return fail("Nemate dozvolu za ovu promenu.");
  if (error.code === "PT409")
    return fail(
      "Podaci su u međuvremenu promenjeni. Osvežite stranicu i pokušajte ponovo.",
    );
  if (error.message === "operation_payload_conflict")
    return fail(
      "Ovaj zahtev je već korišćen sa drugim podacima. Proverite svoje radne prostore ili započnite novi unos.",
    );
  return fail();
}
async function selectOrganization(userId: string, organizationId: string) {
  await rotateOfflineEpoch();
  (await cookies()).set(workspaceCookie(userId), organizationId, {
    ...authCookieOptions(),
    maxAge: 60 * 60 * 24 * 30,
  });
}
export async function beginOnboarding() {
  await requireUser();
  redirect("/onboarding?intent=business");
}

export async function requestWorkspaceEnrollment(
  _previous: MutationState,
  form: FormData,
): Promise<MutationState> {
  await requireUser();
  const values = Object.fromEntries(form) as Record<string, string>;
  const parsed = enrollmentSchema.safeParse(values);
  if (!parsed.success)
    return { status: "error", errors: parsed.error.flatten().fieldErrors, values };
  const { operationId, name, timeZone, plan } = parsed.data;
  const client = await createSupabaseServerClient();
  const { error } = await client.rpc("request_workspace_enrollment", {
    p_id: operationId, p_name: name, p_time_zone: timeZone, p_plan: plan,
  });
  if (error?.message === "enrollment_already_pending")
    return fail("Već imate zahtev koji čeka odluku. Osvežite stranicu da vidite njegovo stanje.");
  if (error) return { ...databaseFailure(error), values };
  redirect("/onboarding?intent=business");
}

export async function switchWorkspace(
  _previous: MutationState,
  form: FormData,
): Promise<MutationState> {
  const user = await requireUser();
  const parsed = idSchema.safeParse(form.get("organizationId"));
  if (!parsed.success) return fail("Izaberite radni prostor.");
  const rows = await accountWorkspaces();
  const target = rows.find((row) => row.organization.id === parsed.data);
  if (!target) return fail("Radni prostor više nije dostupan ovom nalogu.");
  await selectOrganization(user.id, target.organization.id);
  revalidatePath("/", "layout");
  const next = form.get("next");
  if (next) redirect(safeDestination(next));
  redirect(await workspaceHome(target));
}
export async function updateWorkspace(
  _previous: MutationState,
  form: FormData,
): Promise<MutationState> {
  await requireUser();
  const values = Object.fromEntries(form) as Record<string, string>;
  const parsed = updateWorkspaceSchema.safeParse(values);
  if (!parsed.success)
    return {
      status: "error",
      errors: parsed.error.flatten().fieldErrors,
      values,
    };
  const supabase = await createSupabaseServerClient();
  const { error } = await supabase.rpc("update_workspace", {
    p_organization_id: parsed.data.organizationId,
    p_name: parsed.data.name,
    p_time_zone: parsed.data.timeZone,
    p_version: parsed.data.version,
  });
  if (error) return { ...databaseFailure(error), values };
  revalidatePath("/", "layout");
  return { status: "success", message: "Podaci firme su sačuvani.", values };
}
export async function createInvitation(
  _previous: MutationState,
  form: FormData,
): Promise<MutationState> {
  await requireUser();
  const values = Object.fromEntries(form) as Record<string, string>;
  const parsed = inviteSchema.safeParse(values);
  if (!parsed.success)
    return {
      status: "error",
      errors: parsed.error.flatten().fieldErrors,
      values,
    };
  const { organizationId, operationId, email, role, token } = parsed.data;
  const send = form.get("delivery") === "email";
  const args = {
    p_organization_id: organizationId,
    p_operation_id: operationId,
    p_email: email,
    p_role: role,
    p_token_hash: hashInvitation(token),
  };
  const source = form.get("sourceId");
  const parsedSource = source === null ? undefined : idSchema.safeParse(source);
  if (parsedSource && !parsedSource.success) return fail();
  let envelope: string | undefined;
  if (send || parsedSource?.success) {
    const { workspace } = await requireWorkspace(["owner"]);
    if (workspace.organization.id !== organizationId) return fail("Poziv mora pripadati izabranoj firmi.");
    if (send) try {
      if (!invitationMailMode(appOrigin())) {
        return fail("Slanje imejlom trenutno nije podešeno.");
      }
      envelope = sealInvitation(token, `${organizationId}:${operationId}`);
    } catch {
      return fail("Slanje imejlom trenutno nije podešeno.");
    }
  }
  const supabase = await createSupabaseServerClient();
  const { error } = parsedSource?.success
    ? await supabase.rpc("replace_team_invitation", {
        p_organization_id: organizationId,
        p_source_id: parsedSource.data,
        p_operation_id: operationId,
        p_role: role,
        p_token_hash: args.p_token_hash,
        p_envelope: envelope,
      })
    : envelope
      ? await supabase.rpc("create_emailed_invitation", { ...args, p_envelope: envelope })
      : await supabase.rpc("create_workspace_invitation", args);
  if (error) return { ...databaseFailure(error), values };
  revalidatePath("/settings/team");
  return {
    status: "success",
    message: send
      ? "Poziv je stavljen u red za slanje."
      : "Poziv je napravljen. Kopirajte link i prosledite ga pozvanoj osobi.",
    invitationUrl: `${appOrigin()}/invite/${token}`,
    values,
  };
}
export async function acceptInvitation(
  _previous: MutationState,
  form: FormData,
): Promise<MutationState> {
  const user = await requireUser();
  const parsed = tokenSchema.safeParse(form.get("token"));
  if (!parsed.success) return fail("Poziv nije važeći.");
  const supabase = await createSupabaseServerClient();
  const { data, error } = await supabase.rpc("accept_workspace_invitation", {
    p_token_hash: hashInvitation(parsed.data),
  });
  if (error) return databaseFailure(error);
  await selectOrganization(user.id, data);
  revalidatePath("/", "layout");
  redirect(await landingPath());
}
export async function revokeInvitation(
  _previous: MutationState,
  form: FormData,
): Promise<MutationState> {
  await requireUser();
  const organizationId = idSchema.safeParse(form.get("organizationId"));
  const invitationId = idSchema.safeParse(form.get("invitationId"));
  if (!organizationId.success || !invitationId.success) return fail();
  const supabase = await createSupabaseServerClient();
  const { error } = await supabase.rpc("revoke_workspace_invitation", {
    p_organization_id: organizationId.data,
    p_invitation_id: invitationId.data,
  });
  if (error) return databaseFailure(error);
  revalidatePath("/settings/team");
  return {
    status: "success",
    message: "Link poziva je opozvan. Članstvo se menja odvojeno.",
  };
}
export async function updateMember(
  _previous: MutationState,
  form: FormData,
): Promise<MutationState> {
  await requireUser();
  const parsed = memberSchema.safeParse(Object.fromEntries(form));
  if (!parsed.success) return fail("Proverite ulogu i stanje članstva.");
  const { organizationId, membershipId, role, active, version } = parsed.data;
  const supabase = await createSupabaseServerClient();
  const { error } = await supabase.rpc("update_workspace_member", {
    p_organization_id: organizationId,
    p_membership_id: membershipId,
    p_role: role,
    p_active: active === "true",
    p_version: version,
  });
  if (error) return databaseFailure(error);
  revalidatePath("/", "layout");
  return { status: "success", message: "Članstvo je sačuvano." };
}

export async function promoteOwner(
  _previous: MutationState,
  form: FormData,
): Promise<MutationState> {
  const { workspace } = await requireWorkspace(["owner"]);
  const parsed = memberSchema.pick({ membershipId: true, version: true }).safeParse(Object.fromEntries(form));
  if (!parsed.success || form.get("confirmOwner") !== "yes")
    return fail("Potvrdite dodelu vlasništva i pokušajte ponovo.");
  const { membershipId, version } = parsed.data;
  const supabase = await createSupabaseServerClient();
  const { error } = await supabase.rpc("promote_workspace_owner", {
    p_organization_id: workspace.organization.id,
    p_membership_id: membershipId,
    p_version: version,
    p_confirmed: true,
  });
  if (error) return databaseFailure(error);
  revalidatePath("/", "layout");
  return { status: "success", message: "Vlasništvo je dodeljeno." };
}
