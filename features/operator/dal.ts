import "server-only";
import { cache } from "react";
import { notFound, redirect } from "next/navigation";
import { currentUser } from "@/features/auth/dal";
import { createSupabaseServerClient } from "@/lib/supabase/server";

export const operatorAccess = cache(async () => {
  const user = await currentUser();
  if (!user) redirect("/operator/sign-in");
  const client = await createSupabaseServerClient();
  const { data, error } = await client.rpc("operator_console_access");
  if (error || !data || data === "denied") notFound();
  return data;
});

export async function requireConsoleOperator() {
  if (await operatorAccess() !== "ready") redirect("/operator");
}
