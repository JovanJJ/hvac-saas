import { AuthBoundary } from "@/features/auth/auth-screen";
import { AuthForm } from "@/features/auth/auth-form";
import { hasSupabaseConfig } from "@/lib/supabase/config";
import { connection } from "next/server";

async function OperatorSignIn() {
  await connection();
  return (
    <>
      <h1>Prijava operatera</h1>
      <AuthForm mode="sign-in" nextPath="/operator" configured={hasSupabaseConfig()} />
    </>
  );
}
export default function Page() {
  return <AuthBoundary><OperatorSignIn /></AuthBoundary>;
}
export const metadata = { title: "Prijava operatera" };
