# Backend contracts

Use request-scoped Supabase SSR clients and a small server-only data-access layer. Reuse command validation and authorization across Server Actions, Route Handlers and mobile replay. Server Components call the data-access layer directly for reads. This document defines the wire contracts required by the PWA and guest links; internal TypeScript names may evolve.

## Identity and workspace entry points

`/sign-in`, `/sign-up`, `/forgot-password` and `/reset-password` use validated Server Actions. `proxy.ts` refreshes cookie sessions; the DAL independently uses Supabase `getUser()` and requires a confirmed email. Do not authorize from `getSession()` alone. Auth uses the public client key under the caller's session; database migration credentials never participate in runtime requests.

`/account` lists the caller's own active memberships and selects a workspace. UX01 makes `/` a public page with a server-verified account shortcut; it no longer redirects. Authentication actions still use the role-specific landing resolver (`/office` for owners/coordinators, `/today` for technicians, `/onboarding` for accounts without memberships). Anonymous public navigation performs no membership query. Account controls are request-scoped behind Suspense and root responses retain private/no-store headers from the session proxy. A per-user HTTP-only workspace cookie is only a preference: all staff entry points resolve membership again and protect reads near their data source. Missing/revoked membership and disallowed deep links reveal no operational data. See [FRONTEND.md](FRONTEND.md#public-entry--ux01) for the public shell and temporary development-only demo destination.

M7.2 allows the exact business and team onboarding destinations through the authentication return path. The business onboarding page presents workspace creation after an explicit choice. Invitation return paths retain priority when registration starts from a valid invite. Confirmation without the return cookie lands on the account page, where the user can reopen the original invite. Public workspace provisioning approval is scoped to M9.

UX06 requires an explicit choice when multiple active memberships exist and no valid workspace preference is selected. Exactly one membership can be used automatically only when the preference cookie is absent; a stale/revoked preference does not silently select another company. Protected staff entry redirects to `/account?next=...` when a choice is required. Each company row shows the caller's current role; its selection action re-reads active memberships, rejects forged/unavailable organization IDs and then follows an allowlisted internal destination or the selected role's landing. Destination pages and direct APIs independently authorize the selected organization and assignment. No database grants/policies are broadened. An authenticated API caller without a selected workspace receives no offline identity/bundle.

Workspace creation, identity updates, invitation creation/acceptance/revocation and membership changes are validated Server Actions backed by narrow database RPCs. They execute with the verified caller's Supabase session; the app never uses SQL migration credentials or a service-role client for tenant commands. Creation/invitation operation IDs make retries idempotent, and versions make competing updates explicit. Owner commands authorize again under the organization lock; concurrent last-owner changes cannot both succeed.

The owner-only team page creates copyable invitation links for manual delivery. No email is sent by invitation creation. `lookup_workspace_invitation` accepts a token digest and returns limited current preview metadata; `accept_workspace_invitation` independently checks current verified email, expiry and revocation before atomically joining the organization. Reissue creates a new random token and revokes the old pending link. Active existing members retain their current role; an accepted link cannot restore revoked access. Role/active-state updates use explicit membership commands.

`workspace_roster` is scoped to active owners/coordinators; coordinators receive active staff only. `workspace_invitations` and company/team settings are owner-only. Membership lists available by direct table access remain self-scoped. Private audit rows record actor, organization, event type and target identifier without raw tokens. Visit assignment and private-file rules remain later milestones.

`/auth/confirm` accepts allowlisted signup/email/recovery token hashes and strips them by redirecting to a fixed destination. `/auth/callback` exchanges a PKCE code and permits only allowlisted staff routes and high-entropy invitation paths as the next path. Configure the existing stack's email templates and redirect allowlist per [README.md](README.md). Pending signup must preserve the SSR PKCE verifier: call sign-out only if signup actually returned a session. The development mail overlay and real email-link regression are described in [README.md](README.md). Recovery responses do not disclose account existence. A verified signed-in user may also change their password via `/reset-password`; the update ends their Supabase sessions and returns to sign-in. Failed/expired verification links return a recoverable message without provider error details.

The app-owned HTTP-only `teren_auth_next` hint preserves a safe invitation/staff destination during pending signup or recovery. A fresh signup/recovery without a destination clears the older hint. Successful signup/email confirmation consumes it; PKCE callback uses an explicit safe destination first and otherwise the hint. Recovery enters `/reset-password` while preserving the hint, then carries it to sign-in after password change/global sign-out. Final sign-in consumes it and all destinations remain subject to server authorization. The allowlist covers actual register, scheduling, import and maintenance detail routes as well as visit/report/invitation routes; external URLs, traversal, arbitrary query strings and ambiguous non-string values fall back to `/account`. Controlled token tests do not verify SMTP inbox delivery or cross-browser PKCE behavior; the existing provider/redirect-origin acceptance remains required.

All session cookies are HTTP-only and SameSite=Lax, with Secure on HTTPS. Auth responses use private/no-store caching. New-password validation requires at least 12 characters and at most 72 UTF-8 bytes. Provider-side Auth throttling and outbound email configuration remain required. Next.js Server Function argument logging is disabled, and token-bearing callback, invitation and sign-in/sign-up requests are excluded from development access logs. Configure equivalent redaction at the production reverse proxy.

### M7.3 workspace ownership

`create_workspace_invitation` accepts technician or coordinator. Pending legacy owner invitations are unavailable to preview and accept, and their issuing owner can see them in the private invitation list to revoke or replace them. Prior accepted invitations may still resolve an active membership without changing its role.

`promote_workspace_owner` requires an active owner, explicit confirmation and the current version of an active non-owner member in the same company. It locks the organization and membership and writes an audit event in the same transaction. Generic membership edits can retain active ownership or remove it subject to the last-active-owner rule. Restoring a revoked member as owner requires first restoring them in a staff role, then using explicit promotion.

## Requests and permissions

Authenticate each staff entry point, verify the session/claims on the server, then resolve active organization membership. Check the role and visit assignment at the point of mutation. Validate IDs, enums, input lengths, allowed transitions, upload size/type and permitted report fields. Return UI-specific DTOs. User-initiated operations run under the user's authority. The worker and guest-report service use narrowly scoped server-only access paths. Do not trust a client-provided author, role, tenant label, storage path or verification status.

| Entry point | Consumer and contract |
| --- | --- |
| Server Actions for invitations, register edits, scheduling, imports, sharing and office review | Staff web UI. Validate the command and return field errors or a typed success result; revalidate only affected views. Authenticated users may accept a valid invitation matching their verified identity. |
| `GET /api/field/visits/:id` | Assigned staff. Returns a minimal, versioned offline bundle with scheduled systems, public/internal fields appropriate for the technician and relevant system history. |
| `POST /api/field/sync` | Assigned staff. Bounded ordered batch; each operation has `operationId`, `entityId`, `baseVersion`, `type` and `payload`. Respond with a result for each operation; acknowledge successful earlier operations independently. |
| `POST /api/field/attachments/prepare` and `/complete` | Authorize item and visibility, reserve an object ID and issue a short-lived private upload permission. Complete verifies stored object metadata and makes it available for the item. Retrying with the same ID reuses the reservation. |
| Report preview / issue / amend | Issuer (owner/coordinator). Preview uses the same template as issuance; issue/amend freezes data transactionally and returns a revision ID and render state. The office can see render errors and retry the same revision. |
| `GET /r/:token` and `POST /r/:token/receipt` | Guest. Validate token digest, expiry, revocation and revision on each request. Serve that revision privately. POST accepts an explicit acknowledgement and name/role; replay returns the existing acknowledgement for that link. Ordinary page views have no receipt side effect. |

Use `401` for missing or expired authentication, `403` for disallowed actions on a known visible record, `404` for inaccessible object identifiers, `409` for a stale version or mismatched idempotency payload, and `422` for invalid domain input. A successful sync batch may include per-operation conflicts. Sensitive GET responses and public report downloads use private/no-store caching. Public links have high-entropy random tokens, a configurable expiry and a revocation action. Redact tokens from app and proxy logs.

## Visit lifecycle

| Transition | Conditions and effects |
| --- | --- |
| `scheduled/in_progress → cancelled` | Owner/coordinator supplies a nonblank reason and current aggregate version. Retain work, evidence and assignments for office audit; withdraw field access and active schedule visibility. No restore transition is introduced. |
| `scheduled → in_progress` | Assigned technician or operational staff starts the visit. Preserve actual start time. |
| `in_progress → submitted` | Actor is assigned or authorized office staff; every included system has an explicit outcome. Validate follow-ups, timestamps and attachment completion. Commit outcomes and tasks consistently. |
| `submitted → in_progress` | Before issue, owner/coordinator requests a correction with a reason. Field editing resumes. |
| `submitted → issued` | Authorized office actor freezes the snapshot, visit/report number and new revision, and enqueues the PDF render in one transaction. The report can be shared when rendering succeeds. |
| Amendment of issued visit | Authorized issuer supplies a reason and explicit corrections; validates a complete replacement snapshot, appends a new revision referencing the previous revision and updates the latest pointer atomically. Keep old bytes, tokens and receipts bound to their revision. Record corrected operational values/history in the same transaction. |
| Cancellation | Owner/coordinator may cancel a scheduled or in-progress visit with a reason. Preserve recorded work for staff review; remove future assignments from the active schedule. |

In Solo mode the owner may both submit and issue. A field device can queue a submission offline, but only a successful server response marks the visit as submitted. Office review for billing, client receipt and quote approval are independent events. Quote approval and invoice issuance are outside the MVP.

## Replay, jobs and failure handling

1. Scope an operation key to organization, actor and operation UUID. In a database transaction, lock/check the receipt, compare the canonical payload hash, enforce current access, check version, write domain changes and persist the result. A retry with the same payload returns the committed result to a still-authorized caller. A different payload under the same key returns a conflict.
2. Version visit items independently. Two technicians editing different systems can both succeed. Stale edits to the same item return the current safe values/version and allow manual reconciliation. A final submission validates the aggregate and child versions; lock the visit consistently during finalization and writes to prevent late changes slipping into the snapshot.
3. Keep failed photo blobs locally until confirmed. Submit only after required uploads complete or a user explicitly removes the unsubmitted attachment. Show terminal file-validation failures with a recovery action.
4. Use transactionally enqueued jobs with unique logical keys. Workers use a lease, bounded retries/backoff and a visible failed state. Use a deterministic private path for a given revision, conditional writes and a recorded digest so retries cannot replace a different PDF. Share only verified ready artifacts.
5. A maintenance recurrence is keyed by plan and intended local date. Generate a bounded forward window. Preserve existing attended/issued visits when a plan changes. For a monthly date absent in the target month, clamp to month-end while retaining the original anchor. In a daylight-saving gap use the next valid local time; for overlaps use the earlier occurrence and store the resulting instant.
6. Imports preview using a normalized stable site/system key. Report missing values, ambiguous matches and duplicates by row. Capture content and mapping digest; applying that exact confirmed preview is idempotent. Commit a valid batch atomically; update only selected fields on existing records.

Verify expiry during replay, a worker crash after writing an object, two simultaneous submissions, a stale cached visit after reassignment and revocation of a public link. References: [Next.js data security](https://nextjs.org/docs/app/guides/data-security), [Supabase SSR clients](https://supabase.com/docs/guides/auth/server-side/creating-a-client), [Supabase Storage access control](https://supabase.com/docs/guides/storage/security/access-control).

## M2a operation entry points

`/customers`, `/sites`, `/systems`, `/schedule` and `/visits/new` require owner/coordinator access. Register forms and scheduling share server-side validation/authorization and the transactional `save_operation` RPC. The workspace ID comes from verified server context; the RPC independently authorizes it. Stable per-form operation IDs protect repeated submissions. A successful form disables repeat input; refresh starts a new intended creation. Unknown-result retries must retain the original operation ID; durable offline retry storage follows in M4.

`operation_snapshot` serves the office register/schedule and the restricted field schedule. `/today` shows current-day assigned visits, their site-local window, site/address/access note, and planned system codes/rooms. Each visit opens its online field workspace.

## M2b online visit handover

`/visits/[visitId]` reads the restricted `visit_bundle` DTO. Assigned active technicians and active office staff can save findings; `/review` and `/preview` require owner/coordinator access. `visit_review_queue` lists submitted visits on `/office`. All calls use the caller's Supabase session and the active organization resolved by the DAL; each RPC independently checks verified identity and current access. The private staff-label bridge exposes only active staff email labels within an authorized visit, for choosing accountable owners and displaying attribution.

`visit_command(organization, visit, operation, kind, version, data)` implements `save`, `add`, `submit` and `return`. It locks organization then visit, checks current access before replay, binds actor-scoped operation receipts to the exact payload and rejects mismatched retries. Saves compare the item version, retain author/time and increment the aggregate version. Saves on separate items can succeed with their respective versions. The first saved finding starts the visit. Adding an existing same-site system is idempotent and marks it unplanned. Submission compares the aggregate version and atomically validates every item and active follow-up owner/deadline. Submitted visits reject field writes; office return requires a reason and retains correction history even after resubmission.

## M3a photo commands and delivery

`POST /api/field/attachments/prepare` reserves a stable attachment UUID with item, required caption/visibility, original file size/type and the verified caller as author. An equal retry reuses the reservation; changed metadata conflicts. `/upload` accepts bounded multipart data and signs the authenticated Cloudinary upload server-side with overwrite disabled. `/complete` independently reads provider metadata and submits a short-lived HMAC attestation to `attachment_command`; the database validates its actor/organization/object binding before marking the row verified. A direct Supabase call without that proof cannot mark an attachment verified. Upload responses and caller-provided URLs never establish verification.

Every endpoint authenticates the current session and active workspace; the RPCs independently enforce current visit access. Mutation routes require the configured application Origin. Inputs accept JPEG/PNG/WebP up to 8 MiB and verified dimensions up to 40 megapixels. Request bodies are bounded even without Content-Length. Only an editable visit can gain/lose evidence, and every evidence mutation increments its aggregate version. Pending reservations block submission until completed or explicitly removed. Captions/visibility are fixed for a reservation; remove and create a new reservation to change them.

`GET /api/field/attachments/[attachmentId]?visitId=...` serves verified images through an authenticated, private/no-store proxy. `customer=1` additionally denies internal images. Customer DTOs include only verified customer-visible attachment IDs/captions/dimensions, never provider URLs, signatures or private metadata. `/remove` tombstones an unsubmitted attachment before attempting provider deletion; it cannot be revived by a late upload/completion. Removed entries retain a retry-cleanup control if provider deletion fails. The protected provider object may remain until cleanup succeeds; automatic durable cleanup jobs are not implemented in M3a. A removed image is immediately unavailable to new app requests.

Drafts may retain a pending outcome or an incomplete follow-up. Submission blocks pending items, missing repair findings, missing follow-ups for repair/no-access and incomplete or revoked owners. No-access findings require a reason and cannot claim work, parts or measured values. The online pilot form supports temperature/current readings with context, explicit measurement states, decimal commas and multiple part lines. The customer preview/issuance mapping now lives in `hvac_private.customer_report_data` as described below. Photo verification is implemented in M3a; durable client drafts and replay/conflict resolution follow in M4.

## M3b issuance and revision entry points

The owner/coordinator's **Izdaj izveštaj** Server Action sends only visit ID, stable operation UUID and aggregate version to `issue_report`, using the active workspace resolved on the server. The RPC independently reauthorizes before replay and locks organization then visit, using the same order as membership/field/photo commands. It accepts no client-supplied snapshot, issuer, number, locale or job metadata. An atomic success returns the revision ID; the action revalidates office/visit views and redirects to `/office/reports/[revisionId]`.

`report_preview(organization, visit)` and issuance share the database allowlist. `report_revision(organization, revision)` serves frozen data plus current render state, and `report_list(organization)` serves the latest 20 issued records on the office home. Every read requires a verified active owner/coordinator. Assigned/unassigned technicians, other organizations and revoked members cannot issue or retrieve the office revision; raw revision mutation and private queue access remain denied. Permitted revision URLs survive sign-in destination validation.

The issue command requires a submitted visit, complete explicit findings and valid active action owners/deadlines, and rejects reserved or invalid verified uploads. All included customer evidence captures its Cloudinary identity/version and verified metadata. Simultaneous first issues, including different operation IDs, resolve to one revision and one `report-pdf:<revisionId>` job. A mismatched operation payload or stale unissued visit returns HTTP 409 (`PT409`); there is no transient serialization-error retry loop. Issued field/photo mutations are blocked. The office sees locked data and **PDF čeka izradu**, with no download/share action. Worker execution and archived bytes remain M3c, guest access M3d, and amendment M3f.

### M3c archive execution

The dedicated non-staff worker uses `pdf_claim`, `pdf_heartbeat`, `pdf_manifest`, `pdf_complete` and `pdf_fail` through the Supabase API. It persists expected SHA-256/size before `upsert:false` upload, reads back bytes for verification and completes only its live lease. A restart recovers an already uploaded object without replacing it. Missing-object rerenders must match the manifest; mismatches fail closed. Office retry is actor/operation-idempotent and requires current owner/coordinator access.

The web server never launches Chromium or uses SQL/service-role credentials. Staff `/api/office/reports/[revisionId]/pdf` reauthorizes the active workspace and ready artifact, downloads through the caller's Storage session, verifies digest/size and returns private/no-store bytes. No signed URL is exposed. Worker shutdown ends only its own Auth session, preserving other consumers' sessions.

### M3d guest report paths

Office Server Actions derive organization from the verified active workspace, validate the creation form, hash a server-generated 256-bit token and call `create_report_link`. The stable form token/operation make lost-response retries idempotent. Existing link status/revocation is available on the same revision page; raw links can be copied only when created. Default expiry is seven days; supported duration is 1–90 days. Links are delivered manually.

`GET /r/[token]`, `/r/[token]/pdf` and `/r/[token]/photos/[photoId]` use a fresh anonymous public-key client, independent of staff cookies. `guest_report` reauthorizes each request; invalid/expired/revoked links show a neutral unavailable page, while file endpoints return 404. PDF delivery uses the shared archived-byte verifier; photos use the shared frozen-reference image processor. File handlers recheck the capability after provider/Storage fetches. There are no signed download URLs or email side effects. M3e adds explicit receipt POSTs; GET requests have no acknowledgement side effect. Proxy response headers apply private/no-store, no-referrer and noindex to all guest routes, including failures. Production reverse-proxy/access logging must redact the full `/r/` path and the `x-report-token` header.

### M3e receipt POST

`POST /r/[token]/receipt` accepts JSON `{name, role, acknowledged: true}` up to 4 KiB. The web route requires the trusted `APP_URL` Origin, validates fields and calls `acknowledge_report` through a fresh anonymous client. Direct Supabase RPC calls independently validate capability, consent and fields; a staff session cannot substitute a guessed revision ID. Responses are private/no-store, no-referrer and noindex, with no raw input or capability in errors/logs.

The route returns the same recorded receipt on a matching retry (200), rejects different recorded details (409), unavailable capabilities (404), invalid input (422), excessive bodies (413) and unrelated origins (403). GET requests never acknowledge receipt. No additional message is sent or background render queued. The guest form preserves fields after an uncertain response for safe retry, and reload shows the persisted result. Office `report_receipts` remains authorized by active organization and role; a manual refresh fetches new results.

### M3f reviewed amendment

`report_amendment(organization, revision)` returns a safe complete operational replacement and active owner choices only to verified office staff for the latest revision. It excludes internal notes/private reading/material keys. `amend_report(organization, base_revision, operation, visit_version, reason, items)` independently validates access, complete coverage, versions and domain rules; callers cannot supply a ready-made customer snapshot, report number, issuer, identity or evidence. `amendmentSchema` reuses the field-entry schemas at the app boundary; SQL remains authoritative.

The correction form preserves edits through errors, previews the full customer document and submits a stable operation payload. Success redirects to the new immutable revision; history links and visit/preview reads resolve the highest committed revision. Creation, corrected operational values, append-only audit and the render job are atomic. Replays are authorized before return. Original field authors remain identifiable alongside the office correction actor/time. A v2 PDF is rendered by the existing lease/manifest pipeline, then shared/retried/revoked through the existing revision-scoped controls. Receipt and first-issue replay semantics do not follow the latest pointer.

### M3g follow-up commands

`follow_up_list` and `follow_up_command(organization, action, operation, version, kind, data)` require a verified active owner/coordinator. Commands lock organization, source visit and action, authorize before receipt replay, compare the action version and append a private before/after event. `assign` changes active staff owner and deadline; `complete` records an explicit internal completion note, actor and time. A captured `quote` is the quote-preparation task, not a quote approval.

`book` accepts site-local start/end and active assignees for an open repair/revisit action or an open quote with recorded acceptance. It derives the source site/system and calls the existing M2 `save_operation` scheduler atomically. A unique action booking makes exact repeated proposals (even with new operation IDs) return one visit; different proposals conflict. Booking leaves deadline and open state unchanged. M5b owns subsequent schedule edits.

`quote_sent` records dispatch. `quote_accepted` requires prior dispatch and an internal note about the agreement for a site visit. The note lives in the private audit event. Both commands reuse the action version and replay checks. Booking an accepted quote creates a repair visit linked to the source action.

Once an office command manages an action, field saves and amendments may preserve its captured fields but cannot replace/delete it. Item/visit versions advance on office changes, without changing original field attribution. Completed actions retain their historical owner label after deactivation. `return_visit_source` authorizes the return visit and projects only its source system finding/work/access outcome/customer dependency; it grants no access to other source items, internal notes, photos or the entire original visit.

### M4a assigned download boundary

`GET /api/field/offline-context` verifies the current confirmed session and active workspace, returning `{identity, assignments, checkedAt}`. Identity contains the current user/organization IDs, account/organization labels and an opaque device epoch. `assignments` contains only that user's explicitly assigned visit IDs in the active organization; it is used to prune read-only local copies on successful reconnection. Responses are private/no-store and vary by Cookie. Known unauthenticated/unavailable membership returns 401; temporary service failures do not erase working copies. Inventory timestamps reject older overlapping replies.

`GET /api/field/visits/[visitId]` returns `{identity, bundle}` through `offline_visit_bundle`. Every caller, including an owner/coordinator, needs an explicit active assignment. The RPC independently checks verified identity, organization and assignment before reading the visit. Guessed, other-organization and unassigned IDs return a generic 404 from the web route; anonymous callers receive 401. No SQL/service-role credential participates.

Bundle schema 1 freezes download time and visit/item versions with the assigned field data. It excludes the unrelated available-system register, attachment delivery/provider credentials and arbitrary reading/material JSON metadata. The existing narrow return-source projection is included. Photo bytes and synchronization are excluded.

`teren_offline_epoch` is a readable random invalidation nonce, not a session token or authorization credential. Actual Auth/workspace cookies remain HTTP-only. Sign-in/up, sign-out, password changes, verified callbacks and workspace selection rotate the epoch. The client accepts an identity binding only from the authenticated context response matching the current epoch and local boundary marker. Old in-flight responses and an old tab cannot activate another identity's partition. Browser partitioning never substitutes for current server authorization.

### M4b local queue boundary

M4b adds no server write endpoint. Device drafts capture the current actor, downloaded base versions and one stable operation ID; validated queued payloads are still unsent. Online save/submit controls are paused when the same browser has pending drafts. M4c now sends through current authenticated/assigned M2b commands, persists an attempt before transport, acknowledges each operation only after server confirmation and never replaces an attempted payload under its existing ID. Device attribution is provenance, not authorization. See [FRONTEND.md](FRONTEND.md) for storage/identity rules.

### M4c replay endpoint

`POST /api/field/sync` requires the configured application Origin, verified session and active workspace. A maximum 200,000-byte JSON body contains `{userId, organizationId, epoch, operations}`; these identity fields must match the verified context. At most ten ordered operations are accepted. Each operation is `{operationId, entityId, baseVersion, type, payload}` where `entityId` is the visit UUID, `type` is `save` or `submit`, and the payload reuses the online item schema or an empty submit object. Actor identity is derived from the caller's session, never a draft label. Add/return/evidence commands are outside this slice.

Each operation calls `replay_field_command` in its own database transaction through the caller's Supabase session. The wrapper locks organization then visit, checks live membership and explicit assignment (including office callers) before replay, and delegates writes to `visit_command`. Private actor-scoped replay receipts preserve the exact original acknowledgement: item values/version, aggregate version/state, attribution and confirmation time. Matching retries return that result even after a later submission; changed payloads conflict. No SQL/service-role credentials are used at runtime.

The response is `{results: [{operationId, status, acknowledgement?, error?}]}`. Each acknowledgement identifies operation, visit, type and base version, and contains the safe saved item (for save), minimal visit lifecycle fields and confirmation time. Per-operation 404/409/422/503 failures are sanitized. Later operations receive 424 after the first failure; earlier transactions remain committed. Envelope errors return 401/403/409/413/422. All responses are private/no-store. The client sends submission only after all prerequisites are acknowledged; SQL independently validates aggregate versions, every item/action and pending attachments. A changed aggregate requires explicit recovery, not blind rebasing.

### M4d offline photo transport

`POST /api/field/offline-photos/{prepare,upload,complete,remove}` uses the existing M3a `attachment_command`, signed authenticated Cloudinary uploader, independent provider verification and server HMAC. JSON requests are bounded to 10,000 bytes and carry the reservation metadata plus `device: {userId, organizationId, epoch}`. Upload uses multipart `metadata` JSON and `file`, bounded to 8 MiB + 64 KiB. The configured application Origin, current verified session, selected workspace, device binding and explicit assignment are required before provider access. The captured author must match the caller. An office role alone does not grant offline-photo access.

`prepare`, `complete` and `remove` call `replay_photo_command` through the caller's session. The private actor/attachment/phase receipt stores the original acknowledgement and canonical logical payload. Completion excludes expiring proof fields from replay equality while still requiring a fresh valid attestation for the initial mutation. Receipts return cumulative per-phase visit-version effects so a lost/out-of-order acknowledgement can be applied exactly once. Current assignment is checked before receipt replay; domain transitions and image validation remain in M3a.

Before uploading again, the client probes completion. A missing provider image returns 404 `photo_not_uploaded` and permits upload; an unsupported actual format/dimension returns 422 `invalid_photo`, retaining the Blob for correction/removal. Upload failures and service interruptions return 503; identity conflicts return 409, inaccessible records return 404 and expired sessions return 401. Provider URLs, credentials, original error details and verification proofs never reach the client. Each attempt signs/attests afresh; there is no persisted browser upload permission to reuse after expiry. Responses are private/no-store and excluded from the service worker.

Removal persists an inaccessible tombstone and a stable receipt before provider cleanup. If the reservation result was unknown, the wrapper atomically reserves/removes the same ID so a delayed preparation cannot create a new live attachment. Cumulative effects include those own changes; queued submission does not blindly adopt unrelated aggregate versions. A failed provider deletion returns `cleanupPending` without reviving evidence. The original online M3a endpoints remain compatible. Server attachment reservations independently block submission even if a client bypasses the local queue.

### M4e recovery snapshot and reviewed replacement

`POST /api/field/recovery` is a bounded private/no-store read (50,000-byte JSON) requiring the configured Origin and verified `{userId, organizationId, epoch}` binding. It accepts a visit ID, one optional original save/submit envelope and up to 100 local photo IDs. `field_recovery_context` locks organization then visit and requires current explicit assignment before reading the safe bundle, evidence captions/visibility/state, the caller's matching command acknowledgement and caller-owned photo phase receipts. A matching committed operation is acknowledged rather than replaced. Missing/mismatched receipts do not authorize overwriting current values. Anonymous, another tenant and unassigned/revoked users receive no snapshot.

A reviewed sync operation may include `reconcileFrom`, a different previous operation UUID. The sync route then invokes `reconcile_field_command`, preserving the ordinary item/submit schemas and expected versions. This RPC reauthorizes, rejects reuse of a committed predecessor, performs the normal replay/visit command and atomically writes a private reconciliation audit with actor, predecessor/new IDs, exact replacement payload and safe server-before snapshot. Equal retries return the original acknowledgement; changed predecessors/payloads conflict. A new server change after review still returns PT409. Finalized visits and office-managed actions retain their existing protection.

The device atomically archives superseded work and stages the reviewed replacement. Choosing server values is a local adoption, not a server save. Session renewal and assignment restoration keep attempted payloads frozen until acknowledged; they never transfer an operation to a different actor or organization. Conflict status pauses photo upload for that visit. Existing provider and database assignment checks independently deny withdrawn uploads/replays even when an old device copy remains.


### M4f transition boundary

Lifecycle decisions are device-only and add no server endpoint or migration. Sync-before-transition reuses the authenticated M4c/M4d replay and checks durable pending records again before continuing. Keep invalidates the current browser binding before the existing auth/workspace server action; server epoch rotation and every replay's live authorization remain authoritative. Explicit cleanup never changes server receipts/evidence/history. Attempted pending operations and provider cleanup intents cannot be discarded locally until settled, preserving retry IDs after uncertain responses. See [FRONTEND.md](FRONTEND.md) for scope, unsaved-input and shared-device behavior.


### M5a register commands and authorized history

`register_command(organization, entity, operation, kind, version, data)` accepts customer/site/system `update`, `archive` and `restore`, plus unit `create`, `update`, `replace` and `archive`. Kinds use `entity.action`. Unit creation targets the system; replacement/update/archive target the component. Replacement IDs and new-component IDs equal the stable operation UUID. Caller identity comes from verified Auth, never form fields. Payloads are bounded objects; UUIDs, versions, required fields, time zone, field lengths, component role and active ancestors are validated independently in PostgreSQL. Parent IDs cannot be changed. A private audit/receipt stores the original row and exact command/result. SQL authorization precedes replay. See [DATABASE.md](DATABASE.md).

Owner/coordinator Server Actions at register detail routes retain form values on validation/stale errors and require explicit UI confirmation for archive/replacement. They always use the active workspace and caller-scoped Supabase client, then invalidate affected register/schedule/field views. No privileged runtime SQL or new environment variable is used.

`register_detail(organization, kind, entity)` returns a server-owned detail DTO. Office staff can follow the customer → site → system hierarchy; technicians can open only an assigned system. History is read-only, limited to submitted/issued findings for the authorized scope and projected through the report reading/material allowlists. The existing field bundle now includes stable `systemId` links and omits archived add-on systems. Its contact prefers site contact, falling back to customer contact. Unissued previews and first-issue snapshots inherit that mapping; old frozen revisions remain unchanged. Offline downloads retain the system ID, but the complete history page requires connectivity; no new private response is service-worker cached.


### M5b scheduling commands and bounded reads

`schedule_visit_command(organization, visit, operation, kind, version, data)` accepts `reschedule` (`start`, `end`, pinned `timeZone`), `reassign` (`members`) and `cancel` (`reason`). Inputs are bounded and validated again in SQL. Server Actions derive organization/actor from the current verified workspace and preserve form input on domain/conflict errors. Each editor pins its operation ID and version across RSC refreshes; a successful change asks staff to reload before a further command. Organization/visit locking is shared with field commands, so a competing office change and submission cannot both use the same old aggregate version.

`schedule_snapshot` takes inclusive local start-date bounds, optional site/member UUIDs and an include-cancelled flag; it is office-only and limits ranges to 31 days. `schedule_visit_detail` reauthorizes before returning current members, planned instants, cancellation information and before/after audit values. Schedule reads/writes use caller-scoped Supabase; no privileged runtime SQL or new configuration is introduced.

Cancellation withdraws offline inventory, downloads, replay/recovery and photo mutations before provider transport, while preserving office reads. Previous assignees cannot replay even an old committed field/photo receipt. Existing M4 authorization recovery retains unsent data without transferring authorship or automatically rebasing versions. A reschedule alone preserves per-item versions; a previously queued handover with an old aggregate version requires the existing reviewed recovery. Issued snapshots/PDFs and report sharing remain unchanged.

### M5c import preview commands

`/imports` and `/imports/[id]` use authenticated Server Actions and caller-scoped Supabase RPCs; reads go through the server-only import DAL. Upload validates the filename/512 KiB limit, parses CSV/XLSX on the server, computes the original-byte SHA-256, and calls `import_upload`. Its operation ID pins the exact grid/file digest; successful upload redirects to the persisted batch. Mapping submits integer column indices and optional per-record site/system candidate UUIDs to `import_preview`. Both commands reauthorize independently in SQL, bind exact retry payloads, and never mutate business register tables. `import_detail` returns one scoped batch and its latest immutable preview; no history is overwritten. See [DATABASE.md](DATABASE.md) for identity keys, versions and digest contract.

CSV accepts UTF-8 (optional BOM), comma/semicolon/tab delimiters and quoted/multiline fields. XLSX accepts exactly one worksheet with inline/shared text or numeric values; numeric formatting is not interpreted, so serial numbers with initial zeros must be text. Reject formulas, macros, external workbook links, XML DTD/entities, unsupported cell types, malformed XML/ZIP and out-of-range sparse coordinates. ZIP extraction limits 100 entries, 2 MiB per entry and 8 MiB total declared expansion before decompression; fixed-size extraction buffers and XML depth/token/cell bounds limit parsing. Nothing executes formulas or resolves external XML resources. Unsupported files explain how to export a value-only, single-sheet file.

M5c exposes preview only. A corrected file is a new batch; changed mapping/resolutions append another digest-bound preview. M5d owns exact confirmation, stale-preview rejection, selected-field apply and business idempotency.

### M5d exact confirmation and apply

The import page now offers **Potvrdi i primeni uvoz** only for a current, valid saved preview. The Server Action validates batch/preview/operation UUIDs, SHA-256 digest and the explicit confirmation checkbox, reauthorizes the active office workspace, then delegates to a server-only DAL using the caller-scoped `import_apply` RPC. No browser-proposed row values, target IDs or counts participate in apply; SQL loads the immutable preview and original parsed grid itself. See [DATABASE.md](DATABASE.md) for the full atomic validation, selected-field write and replay contract.

A stale/conflicting preview reports that this request wrote nothing and requires refresh/review; SQL service/network uncertainty asks staff to check the saved result or retry the same operation. Successful apply revalidates import/register, visit, Today, office and schedule views and returns the persisted result through `import_detail`. Losing the web response does not roll back a committed application or duplicate it on retry. A batch becomes read-only after application; use a separate upload for subsequent changes. There is no background apply job, raw runtime SQL, privileged credential, new file format or additional body limit.

### M5e plan commands and recurrence preview

`/maintenance`, `/maintenance/new` and `/maintenance/[id]` resolve the active office workspace through the existing staff shell and server-only DAL. Create/edit/toggle Server Actions validate IDs, versions, local date/time, bounded duration/interval and explicit system/team selections; SQL independently authorizes and validates through `maintenance_plan_command`. Command operation IDs are retained for unchanged retries and rotate when input changes. A successful configuration save asks for a deliberate reload before another edit; pausing/resuming cannot silently rebase an already-open metadata editor.

`maintenance_editor`, `maintenance_list` and `maintenance_detail` return scoped minimal DTOs. `maintenance_preview` returns six draft occurrences without persisting anything; its response carries a browser revision marker so changed input cannot be presented as the current preview. SQL, not browser time arithmetic, owns month-end and zone resolution. See [DATABASE.md](DATABASE.md) for the canonical calculator and the deliberate difference from one-off overlap handling.

Plans configure maintenance visits, their covered systems, assigned team and elapsed duration. M5f owns durable generation, deduplication by intended occurrence, and handoff to scheduling. M5e does not queue jobs, create visits or change historical field/report state. Resume requires currently valid active references; pause can disable a broken plan. No worker/provider credential or runtime SQL connection is added.

### M5f enqueue, execute and recover recurring visits

Saving/resuming an active plan enqueues a bounded forward job in the same transaction. `/maintenance/[id]` offers **Pripremi posete** for an explicit future window and **Ponovi pripremu** for a failed current-version job. Server Actions validate scoped IDs/version/window, authorize the active workspace and execute caller-scoped `maintenance_generation_command`; they never spawn a process. Stable operation identities survive an uncertain response and are distinct for each new retry series. The read-only generation DTO omits all claim material. See [DATABASE.md](DATABASE.md) for locks, unique keys, limits and failure semantics.

The dedicated worker now ticks due plans and consumes one maintenance job plus one PDF job per normal loop. `--revision UUID` preserves PDF-only operation; `--plan UUID` isolates tick/claim/execute to one maintenance plan; `--maintenance-only` omits PDF consumption. All runtime calls reuse the existing worker Supabase identity, never SQL/service-role credentials. Claims remain separate from atomic execution, so an abruptly killed process is recovered by lease expiry. The worker logs only job/plan IDs, state and allowlisted failure codes. Its existing health-file/shutdown/session behavior is retained.

Generated attendance uses the common private scheduler with validated explicit instants; M2 scheduling still interprets its own local inputs. The generator does not reschedule or reassign old attendance when a plan changes and does not reopen cancelled occurrence keys. Generated visits feed the existing Today, online/offline finding, submission and report flow. A technician sees planned-maintenance context but no office plan access. Same-organization office users can follow a visit/schedule source link back to the plan.

### M5g office queue reads

`/office/actions` now accepts bookmarked GET filters and switches between action and maintenance queues. Its server-only DAL reauthorizes owner/coordinator membership, validates filters and calls caller-scoped `office_work_queue`, alongside the existing authorized roster read. Pagination retains all applied filters. Invalid web query values fall back to a warned default; direct SQL/API calls independently reject invalid combinations. Detail, assignment, completion, return booking and maintenance preparation reuse existing commands. A live cancellation/reschedule appears on the next queue read, without rewriting the source action.

A maintenance proposal is a calculator result, not a reserved slot. Office staff follow its plan link to prepare attendance; source-linked return proposals lead to the existing action's booking form. There is no automatic availability search, notification, action completion, deadline replacement, receipt acknowledgement or billing transition. See DATABASE for the bounded proposal lookahead and local-date semantics.

### M5h receipt and billing preparation

`/office/handover` presents separate receipt and billing queues through a server-only, caller-session DAL; `/office/handover/[visitId]` shows live billing state and retained audit. GET filters are validated in the application and independently in `handover_queue`. Receipt refresh is an explicit read, never an acknowledgement. Source links open the exact report revision or full office visit review. Sharing continues through the existing revision page; no message or provider call is added.

`billingAction` requires owner/coordinator membership, validates UUIDs, both versions, boolean intent and required note, then calls `billing_review_command`. A mounted form pins its original versions/operation ID and preserves its note after conflict or uncertainty. Success revalidates only the handover subtree and offers a deliberate reload for a new operation. The SQL command serializes office races with field/report commands and reauthorizes before replay. No runtime SQL credential, service-role key, invoice endpoint or background job is introduced. See DATABASE for the stale-ready/recheck semantics and independent revision receipts.

### M5i scoped CSV downloads

`/settings/exports` authorizes owner-only catalog reads through the server-only export DAL. `GET /api/office/exports` checks the confirmed session and active workspace, validates up to six distinct dataset choices and optional site scope, then calls `owner_export` through the caller's Supabase session. SQL rechecks ownership, including direct API calls. Unknown query keys/duplicate site parameters are rejected. The request cannot choose another organization. All success/error responses use private/no-store, Cookie variation, nosniff and no-referrer headers; denied downloads return 401/404, invalid input 422, size rejection 413 and recoverable service failure 503 without source details.

One selected dataset is a UTF-8 BOM, semicolon-delimited CSV with CRLF records and Serbian Latin headers. Multiple selections become a ZIP of CSV files and an allowlisted `manifest.json`, all derived from one SQL snapshot. The manifest records scope, schema/time, counts, column keys/labels and CSV encoding. File names contain only fixed dataset labels, UUID scope and timestamp date. Empty datasets contain the same header row. Nulls encode as empty cells; booleans/numbers retain explicit values. IDs and serials remain literal text bytes; spreadsheet import should set their columns to Text to preserve automatic-type-sensitive strings such as leading zeros.

Every CSV cell is quoted and embedded quotes are doubled. Untrusted strings starting with formula operators (including leading whitespace/control and full-width variants), tab, CR or LF receive a leading U+0009 text prefix. The prefix is retained in machine-read CSV and documented in the manifest; no executable `="value"` wrappers are used. This follows the Excel-oriented mitigation in [OWASP CSV Injection](https://community.owasp.org/attacks/CSV_Injection); spreadsheet applications and later transformations differ, so it is not a universal round-trip guarantee. The serializer emits only declared columns and caps encoded CSV output at 32 MiB. The existing pinned `fflate` dependency builds the ZIP; no package, provider, SQL runtime credential, stored artifact or worker is added.

### Confirmation delivery modes

Registration/recovery still use the existing Supabase Auth commands and verification routes. Development Inbucket capture does not deliver externally. The explicit external-mail script discovers the active Compose project, validates private SMTP settings, removes only known mail-mode overrides, validates the merged configuration silently and recreates Auth alone. It keeps email confirmation enabled and derives allowed redirects from the app's actual `APP_URL`. Neither mode changes business tables or creates a confirmed account without its existing flow. External configuration checks do not prove real inbox delivery; see [deploy/SMTP.md](deploy/SMTP.md).

### UX07 public demonstration requests

`/demo` accepts pre-organization contacts through the `submitDemo` Server Action and caller-key Supabase RPC `submit_demo_request`. This deliberately anonymous command creates no account, membership, trial, subscription or visit. The server trims and validates name (1–100), email (up to 254), service name (1–160), optional exact `solo|tim` selection and a UUID operation identity. A hidden honeypot rejects automated form input. PostgreSQL independently validates public API inputs and serializes insertion/quota checks. Only a matching persisted operation UUID produces success; errors return generic messages without provider diagnostics/contact logging. Inputs remain in the form after validation, transport and storage failure. Pending disables submission. Editing starts a new operation; unchanged retries reuse the same UUID. Concurrent exact retries return the original receipt; changed payload reuse fails. IDs last for the mounted form, not across a reload/new tab.

The destination is the private database operator inbox, **not an outgoing email**. An operator with authorized SQL-tooling credentials runs `npm run demo:leads -- --recent` to read the latest 50, or `npm run demo:leads -- RECEIPT_UUID` for one. This read-only local command deliberately prints contact details: use a private terminal, never shared CI logs. No web listing, tenant account role or Auth SMTP setting grants lead access. Operators must check this inbox and manually reply to arrange a time. No mail is sent automatically; external Auth SMTP remains untouched. Before public launch designate the person/checking cadence and verify their access to an actual submitted request; the local acceptance used fictional contacts and the real retrieval command. Provider/operator identity, retention/deletion wording and privacy publication remain UX08, and staging remains deferred.

Admission is bounded at 3 new requests per normalized email in rolling 24 hours and 100 globally in rolling one hour; confirmed retries bypass quota consumption. Limits are enforced in PostgreSQL across instances and direct API clients, without collecting IP addresses or trusting forwarded headers. This is a pilot cap, not a CAPTCHA or verified-email ownership check. `npm run test:demo-db` verifies boundaries, quotas and storage failure inside a rolled-back transaction; Playwright verifies HTTP replay, operator retrieval and responsive form states. Runtime uses the existing client API key, never `DATABASE_URL` or service-role credentials.

## Planned access and delivery commands (M7–M13)

Use [the role and plan matrix](SPEC.md#workspace-plans-and-permissions) for page reads, Server Actions, Route Handlers, offline sync and direct Supabase access. A verified account with no active membership can manage its own enrollment or accept an invitation. Resolve the selected organization, current active membership, allowed role, plan and assignment as required by each operation. Never derive these from signup metadata, an email domain, a hidden field or the selected menu. Scope the organization's own ID into reads as well as writes. Keep existing office review authority separate from edits attributed to an assigned fieldworker.

| Operation | Caller and effect |
| --- | --- |
| Request/decide pilot workspace | Verified applicant requests Solo or TIM. A restricted operator approves or declines. Replayed approval returns the same organization. The old public workspace creation RPC must enforce this policy too, or lose its executable grant. |
| Invite/manage staff | Active TIM owner. Invite technician or coordinator, default technician. Fresh promotion to owner requires an explicit separate owner decision. Recheck seats, plan and last owner in the transaction for create/reissue/accept/reactivate/role change. Preserve idempotence of accepted invitations without restoring removed membership. |
| Start Solo visit | Active Solo owner chooses an active site and systems. In the existing scheduling transaction, assign the owner's membership, apply site-local scheduling rules and return the visit ID on first save or retry. Open its field form. Apply Solo assignment defaults also to advance bookings, maintenance and return visits. |
| Email team invitation | Active TIM owner selects email delivery or copy only. Queue the email against the existing seven-day, email-bound invitation; confirmation is via Supabase Auth as today. Opening the URL previews the invitation; membership changes only on explicit acceptance. Explicit reissue rotates the token and invalidates older deliveries. |
| Email assigned visit (optional) | TIM owner/coordinator selects an existing active assignee on a scheduled visit. Resolve the recipient server-side; send a normal authenticated visit deep link. Validate organization, active membership, current assignment and visit state at enqueue, dispatch and open. Signing in or following a forwarded email grants no new membership or assignment. |
| Read operator directory | Trusted operator only. Provide paginated search for accounts and workspaces, including no-membership and pending cases, plus narrow audited enrollment/plan commands. No customer impersonation, evidence browsing or tenant-role grants through this surface. |

Use the [database seat and retry contracts](DATABASE.md#planned-workspace-enrollment-seats-and-email). Rate-limit sends per actor, target and organization. Separate queued, provider-accepted, failed and unknown from membership accepted. Only label delivery confirmed if the provider supplies trustworthy delivery evidence. After an ambiguous timeout, use provider idempotency/status lookup if available; otherwise show unknown and require an explicit reissue or resend. Mail failures leave copy-link delivery available. Never log a full invite URL, email body or token.

### M8.3 operator plan command

Provision a dedicated database login for each operator on the management connection. An administrator grants the login `hvac_plan_operator`; use a password manager or the database client's interactive password prompt. Supply that login's URL as `WORKSPACE_PLAN_OPERATOR_DATABASE_URL` to the CLI. Tenant Auth roles and the web runtime have no access to this command.

Run the following with the company's UUID. Use the version printed by `inspect` and generate a fresh operation UUID for each intended change.

```sh
npm run workspace:plan -- inspect ORG_UUID
npm run workspace:plan -- preview ORG_UUID VERSION tim 5 OPERATION_UUID
npm run workspace:plan -- apply ORG_UUID VERSION tim 5 OPERATION_UUID
```

Use `solo 1` for a downgrade. For reductions, review outstanding device work with the company owner, then pass `--devices-reviewed` to preview and apply. Resolve the returned blocker codes by removing excess membership or reservations, revoking live invitations, resolving outstanding visit assignments, or updating or pausing enabled maintenance plans. A stale version requires a new inspection. Repeat an uncertain apply with the same operation UUID and arguments. Billing remains manual.

Mobile reconnect reads the current plan version and assignment IDs from `offline_workspace_context`. The existing identity partition and sync/keep workflow preserve saved local work and its author. Staff see the latest plan from the server on the next navigation.

### M9.1 operator enrollment

On **Vodim svoj servis**, the verified user requests Solo or TIM and sees their request status. Approval creates a company and its first owner. The applicant can open that company from the approved request or **Moj nalog**. The team invitation flow stays available while a request is pending.

In a restricted management connection, provision a named database login and grant it `hvac_enrollment_operator`. Set `WORKSPACE_ENROLLMENT_OPERATOR_DATABASE_URL` to that login's connection URL. From a private terminal, use:

```sh
npm run workspace:enrollment -- pending
npm run workspace:enrollment -- approve REQUEST_UUID
npm run workspace:enrollment -- decline REQUEST_UUID
```

The pending list contains applicant email and requested business details. If it returns a `nextCursor`, pass it as an argument to `pending` to continue. Use the exact request UUID when deciding. If a response is lost, repeat the original decision. The command returns the existing result and preserves the original decision actor and time.

### M9.2 operator directory

Use the existing enrollment operator login and `WORKSPACE_ENROLLMENT_OPERATOR_DATABASE_URL` in a private terminal.

```sh
npm run workspace:enrollment -- accounts 'IMEJL_ILI_DEO_ADRESE'
npm run workspace:enrollment -- companies 'NAZIV_ILI_DEO_NAZIVA'
npm run workspace:enrollment -- companies COMPANY_UUID
```

Both commands accept an exact UUID or a literal, case-insensitive substring. Each page returns up to 25 matching accounts or companies. Keep the same search text and append the returned `nextCursor` to see the next page. Account results show confirmation time, roles across companies and the pending or most recent request. Company results show the current plan, occupied and reserved seats, membership state and the approved request if one provisioned the company.

Use the directory to identify the person, company and current request state. Use the request UUID from `pending` with the existing `approve` or `decline` command to record a pilot decision. The decision keeps its original operator and timestamp. Directory output contains email addresses and belongs in the private operator terminal.

### M9.3 private operator console

Use a dedicated confirmed Supabase Auth account without tenant memberships. A database administrator provisions that account by inserting its Auth user UUID into `hvac_private.operator_console_accounts`. Provision only verified human accounts. Connect to the management database and use the confirmed account UUID:

```sql
insert into hvac_private.operator_console_accounts(user_id)
select u.id from auth.users u
where u.id = 'OPERATOR_AUTH_USER_UUID'::uuid
  and u.email_confirmed_at is not null
  and not exists (select 1 from public.memberships m where m.user_id=u.id and m.active)
  and not exists (select 1 from hvac_private.pdf_worker_identity w where w.user_id=u.id);
```

Open `/operator/sign-in`, sign in as that operator and add the displayed time-based secret to an authenticator app on first use. Enter the six-digit code. Later sign-ins challenge the verified factor. Disabling the console account in the private table takes effect on the next protected request. Browser operator accounts and CLI database logins are provisioned independently.

The **Zahtevi**, **Istorija odluka** and **Pretraga** views page through their results. A request detail names the applicant, company and plan in the confirmation box. Both console and CLI use the same locked decision transaction. The audit records the browser operator as `auth:USER_UUID` and the CLI operator by database login.


## M10.1 Solo visit start

Migration 066 adds the authenticated `start_solo_visit` command. Within the organization lock, it requires a verified active Solo owner, validates the active site, customer, systems and submitted site-local times, and reuses the scheduling insert. It records the actual start timestamp and the operation receipt in the same transaction. Matching retries return the original visit ID. The advance, return and maintenance write commands derive the Solo owner membership under the same lock. TIM commands keep their explicit assignment inputs.

### M12.1 invitation delivery

`create_emailed_invitation` uses the same owner/TIM authorization, seat reservation and reissue logic as copy-only creation. In the same transaction it stores one encrypted delivery request per invitation operation. The sender claims a lease through `hvac_mail`, takes the recipient and metadata from the stored live invitation, checks the decrypted token's digest, and builds the existing invitation URL from the configured app origin. The 30-minute envelope is scoped to the organization and invitation. Terminal delivery results erase the envelope. SMTP acceptance is independent of membership acceptance. Viewing an invite is a read. Accepting it still requires the matching verified identity and an explicit action.

### M12.2 invitation recovery

The sender claims a lease, then validates the live invitation again immediately before handing the message to SMTP. Revoked, superseded, expired or consumed invitations are suppressed. An explicit temporary SMTP rejection can retry after 10 and 20 seconds, within the original envelope's 30-minute lifetime, for up to three attempts. Permanent rejection fails immediately. Missing or ambiguous acknowledgement and an expired sending lease become unknown. These jobs do not retry automatically. The sender erases the envelope in terminal states.

The TIM owner can create a replacement link to copy or create a replacement and email it. Replacement resolves the stored recipient, rejects stale source invitations and uses the existing seat reservation transaction. The previous pending link is revoked by the same transaction. Only one new email operation per organization and normalized address is admitted per 60 seconds. Replays of a committed operation keep their original queue entry. After a refresh, create a replacement if the original link is no longer displayed.

### M13.1 Visit dispatch

An active TIM owner or coordinator queues an operation for one eligible assignment from a scheduled or in-progress visit. The database resolves the recipient from the live membership and verified Auth email. The worker rechecks the assignment just before SMTP. The email contains the company and canonical authenticated visit URL. A recipient with another active company can open the assigned company through the standard workspace switch and device-work guard. The normal visit read still authorizes the visit after switching. Anonymous requests go through sign-in with the same visit destination.

### M13.2 Dispatch recovery

Dispatch status is scoped to the visit and assignee. SMTP acceptance records the relay response separately from visit progress. A temporary SMTP rejection permits two automatic retries after 10 and 20 seconds while the original 30-minute send window remains open. Unknown acknowledgement requires a deliberate manual retry with confirmation. Manual retries verify the latest failed or unknown operation, preserve the same visit and enable the usual cooldown checks. Matching replays return the existing operation.

Reassignment and cancellation stop queued jobs in the same transaction. Reassignment validates the final assignment set so rewriting the same assignee preserves their queued job. Immediately before mail handoff the worker checks pilot enrollment, visit state, current assignment, active membership and verified address. Opening the authenticated visit link continues to require current access.
