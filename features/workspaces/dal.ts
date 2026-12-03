import "server-only";
import { cache } from "react";
import { cookies } from "next/headers";
import { notFound, redirect } from "next/navigation";
import { createHash, randomBytes, randomUUID } from "node:crypto";
import {
  accountWorkspaces,
  currentUser,
  requireUser,
} from "@/features/auth/dal";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import type { StaffRole } from "@/lib/supabase/database.types";
import { tokenSchema } from "./validation";
import { safeDestination } from "@/features/auth/validation";

export const workspaceCookie = (userId: string) => `teren_workspace_${userId}`;
export const hashInvitation = (token: string) =>
  createHash("sha256").update(token).digest("hex");
export function newInvitation() {
  return {
    operationId: randomUUID(),
    token: randomBytes(32).toString("base64url"),
  };
}
export const selectedWorkspace = cache(async () => {
  const user = await requireUser();
  const workspaces = await accountWorkspaces();
  const selected = (await cookies()).get(workspaceCookie(user.id))?.value;
  return {
    user,
    workspaces,
    workspace: selected
      ? workspaces.find((row) => row.organization.id === selected)
      : workspaces.length === 1 ? workspaces[0] : undefined,
  };
});
export async function requireWorkspace(roles?: StaffRole[], destination?: string) {
  const context = await selectedWorkspace();
  if (!context.workspaces.length) redirect("/onboarding");
  if (!context.workspace)
    redirect(destination ? `/account?next=${encodeURIComponent(safeDestination(destination))}` : "/account");
  if (roles && !roles.includes(context.workspace.role)) notFound();
  return { ...context, workspace: context.workspace };
}
export async function landingPath() {
  const user = await currentUser();
  if (!user) return "/sign-in";
  const context = await selectedWorkspace();
  if (!context.workspaces.length) return "/onboarding";
  if (!context.workspace) return "/account";
  return workspaceHome(context.workspace);
}
export async function isSoloOwner(workspace: { role: StaffRole; organization: { id: string } }) {
  return workspace.role === "owner" &&
    (await workspacePlan(workspace.organization.id))?.plan === "solo";
}

export async function workspaceHome(workspace: { role: StaffRole; organization: { id: string } }) {
  return workspace.role === "technician" || await isSoloOwner(workspace) ? "/today" : "/office";
}

export async function ownerRoster(organizationId: string) {
  await requireUser();
  const supabase = await createSupabaseServerClient();
  const { data, error } = await supabase.rpc("workspace_roster", {
    p_organization_id: organizationId,
  });
  if (error) throw new Error("Nije moguće učitati članove tima.");
  return data;
}
export async function ownerInvitations(organizationId: string) {
  await requireUser();
  const supabase = await createSupabaseServerClient();
  const { data, error } = await supabase.rpc("workspace_invitations", {
    p_organization_id: organizationId,
  });
  if (error) throw new Error("Nije moguće učitati pozive.");
  return data.map((invitation) => ({
    ...invitation,
    expired: new Date(invitation.expires_at).getTime() <= Date.now(),
  }));
}
export async function invitationPreview(token: string) {
  if (!tokenSchema.safeParse(token).success) return null;
  const supabase = await createSupabaseServerClient();
  const { data, error } = await supabase.rpc("lookup_workspace_invitation", {
    p_token_hash: hashInvitation(token),
  });
  if (error) throw new Error("Poziv trenutno nije dostupan. Pokušajte ponovo.");
  return data?.[0] ?? null;
}
export async function workspaceEnrollments() {
  const client = await createSupabaseServerClient();
  const { data, error } = await client.rpc("my_workspace_enrollments");
  return error ? null : data;
}

export const workspacePlan = cache(async (organizationId: string) => {
  const client = await createSupabaseServerClient();
  const { data, error } = await client.rpc("workspace_plan", {
    p_organization_id: organizationId,
  }).single();
  return error ? null : data;
});

export async function workspaceSeats(organizationId: string) {
  const client = await createSupabaseServerClient();
  const { data, error } = await client.rpc("workspace_seats", {
    p_organization_id: organizationId,
  }).single();
  return error ? null : data;
}
