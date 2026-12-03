import type { Database, StaffRole } from "@/lib/supabase/database.types";

export type Enrollment = Database["public"]["Functions"]["operator_console_requests"]["Returns"][number];

export type Entitlement = {
  plan: "solo" | "tim"; seat_limit: number; used_seats: number; reserved_seats: number;
};
type Membership = { role: StaffRole; active: boolean };
export type DirectoryRow = {
  id: string;
  enrollment: { id: string; state: Enrollment["state"]; requested_plan: Enrollment["plan"] } | null;
} & ({
  email: string; email_confirmed_at: string | null; created_at: string;
  memberships: (Membership & { organization_id: string; company: string; entitlement: Entitlement | null })[];
} | {
  name: string; entitlement: Entitlement | null;
  memberships: (Membership & { account_id: string; email: string; email_confirmed_at: string | null; created_at: string })[];
});
export type DirectoryState = {
  error?: string; rows?: DirectoryRow[]; nextCursor?: string;
  kind?: "accounts" | "companies"; search?: string;
};
export const enrollmentLabels = { pending: "Čeka odobrenje", approved: "Odobren", declined: "Odbijen" };
export const planLabel = (plan: "solo" | "tim") => plan === "tim" ? "TIM" : "Solo";
export function dateLabel(value: string) {
  return new Intl.DateTimeFormat("sr-Latn-RS", {
    dateStyle: "medium", timeStyle: "short", timeZone: "Europe/Belgrade",
  }).format(new Date(value));
}
