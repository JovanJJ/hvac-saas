import type { VisitItem } from "@/features/visits/model";
export type ReportPhoto = {
  id: string;
  caption: string;
  width: number;
  height: number;
  provider: "cloudinary";
  deliveryType: "authenticated";
  publicId: string;
  assetId: string;
  assetVersion: number;
  format: "jpg" | "png" | "webp";
  bytes: number;
};
export type ReportItem = Pick<
  VisitItem,
  | "code"
  | "room"
  | "model"
  | "serial"
  | "planned"
  | "outcome"
  | "work"
  | "finding"
  | "noAccessReason"
  | "parts"
> & {
  readings: (Omit<VisitItem["readings"][number], "unit"> & {
    unit: string | null;
  })[];
  photos: ReportPhoto[];
  followUp: {
    kind: "quote" | "repair" | "revisit";
    owner: string;
    dueDate: string | null;
    customerAction: string;
    state?: "open" | "completed";
    completedAt?: string | null;
  } | null;
};
// Matches the single database allowlist in hvac_private.customer_report_data.
export type CustomerReport = {
  schemaVersion: 1;
  actionStateVersion?: 1;
  readingContextVersion?: 1;
  templateVersion: "service-report-v1" | "service-report-v2";
  amendment?: { reason: string; previousRevision: number };
  locale: "sr-Latn-RS";
  branding: { displayName: string; logo: null; accentColor: string };
  company: string;
  visitId: string;
  reference: string;
  revision: number | null;
  issuedAt: string | null;
  issuer: string | null;
  customer: string;
  contact: string;
  site: string;
  address: string;
  start: string;
  actualStart: string | null;
  timeZone: string;
  visitType: string;
  technicians: string[];
  completedAt: string | null;
  totals: { planned: number; inspected: number; actions: number };
  items: ReportItem[];
};
export type ReportPreview = {
  visitVersion: number;
  revisionId: string | null;
  data: CustomerReport;
};
export type RenderState = "queued" | "rendering" | "ready" | "failed";
export type ReportRevision = {
  latestRevisionId: string;
  previousRevisionId: string | null;
  reason: string | null;
  history: {
    id: string;
    revision: number;
    issuedAt: string;
    reason: string | null;
  }[];
  id: string;
  visitId: string;
  issuedBy: string;
  issuedAt: string;
  revision: number;
  renderState: RenderState;
  attempts: number;
  availableAt: string;
  lastError: string | null;
  artifact: {
    path: string;
    sha256: string;
    size: number;
    createdAt: string;
  } | null;
  data: CustomerReport;
};
export type ReportListEntry = {
  revision: number;
  id: string;
  number: string;
  site: string;
  issuedAt: string;
  renderState: RenderState;
};
