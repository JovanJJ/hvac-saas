# Project state

## Quote follow-up and linked repair visits

- Office owners and coordinators record **Ponuda poslata**, then **Klijent prihvatio** with an internal note documenting the agreement for a site visit.
- Accepted open quotes expose **Zakaži povratnu posetu** in **Sledeće radnje**. The scheduler creates a repair visit for the original site and system. The action retains its deadline and stays open until explicitly completed.
- Migrations **056–057** are applied to the local development database. Migration 056 extends the existing follow-up RPC and queue. Authorization, action versions, private audit events and one booking per action are enforced in PostgreSQL. Acceptance notes are exposed only through the office read.
- Existing quotes start with no recorded dispatch or acceptance. Historical completed quotes remain closed. Customer report receipts and quote acceptance are separate workflows.
- Follow the contracts in [BACKEND.md](BACKEND.md#m3g-follow-up-commands) and [FRONTEND.md](FRONTEND.md#m3g-office-actions). Apply versioned migrations before running the updated UI. Staging remains deferred.

## M7.1 workspace permission audit

Signup creates an Auth identity. Email confirmation establishes a verified session, and a protected staff page sends a verified person with zero memberships to onboarding. `create_workspace` gives its caller ownership only of the company it creates. An invitation grants the role stored on that invitation after verification of the recipient's email. `selectedWorkspace` resolves the preference cookie against current memberships, and `requireWorkspace` checks the role for that company. Database commands and private evidence reads check tenant and assignment independently.

The same person can own company A and work as a technician in company B. This is intentional multi-company behavior. The current onboarding flow also lets a verified employee create a separate company. M7.2 owns the change that makes joining an employer and creating a company separate choices. M7.1 adds browser coverage for those cases and leaves onboarding and permissions as implemented unless the audit reproduces a leak.

The local audit reproduced all three entry cases on phone and desktop without finding a role leak. The assigned technician could open the employer visit after selecting the employer. The unassigned technician and the same member with the other company selected could not open it. The direct SQL checks passed for identity, workspace commands, register and scheduling, exports, handover, offline visit reads and private evidence. The browser run passed ten cases, including the new dual-role case on both widths. Two public copy checks expected production-only privacy link visibility and failed against the development server, which exposes the draft link. Targeted ESLint and type checking passed.

## M7.2 business and team entry paths

Signup, account and onboarding now distinguish running a service business from joining a team. Only the business onboarding view shows the company creation form. Existing members reach it through an explicit account action that retains the offline workspace transition safeguards. The team view explains how to request an invitation, and the original invitation remains the recovery path when confirmation opens without the original browser's return cookie. Workspace selection and membership roles remain company scoped. M7.3 covers owner grants, and M9 covers provisioning approval.

Type checking, targeted ESLint and the diff check passed. The workspace and invitation audit passed all 12 selected phone and desktop cases across the main run and an isolated retry. The desktop wrong-account response was still pending at the first assertion timeout and passed on rerun. The cross-browser case used a disposable confirmation token with no SMTP delivery.

## M7.3 explicit ownership grants

Migration 059 was applied to local development. Ordinary invitations default to technician and offer coordinator. Pending legacy owner invitations cannot grant access and are listed for the issuing owner to revoke or replace. Owners can grant ownership to an active member from **Tim i pozivi → Dodeli vlasništvo** with explicit confirmation. The database checks the active owner, company, target version and membership state and records a separate audit event. Existing co-owners remain active, and the organization lock protects the last active owner during concurrent edits.

Both rollback SQL suites passed. All four selected browser and direct API checks passed across phone and desktop, including the confirmation form, forged role denial, coordinator denial and concurrent last-owner protection. Targeted lint, type checking and the diff check passed. Plan and capacity enforcement begins in M8.1.

## M8.1 workspace plan foundation

Migration 060 is applied locally. The dry run found two existing companies with one and two active members, no reservations, one outstanding visit assignment in total, and no enabled maintenance assignments or blocked owner invitations. Both were classified as TIM with five seats. New development workspaces start as Solo with one seat. **Podaci firme → Plan firme** reads the stored plan and capacity using the selected company and verified owner session. Operators can review legacy classifications with `node scripts/workspace-plan-inventory.mjs --legacy`.

Rollback verification covered existing companies with one, two, and six active members. The six-member company was provisioned with seven TIM seats after counting one distinct valid reservation. Membership IDs, roles and versions were preserved. The check also covered Solo creation replay, owner reads, technician and cross-company denial, and rejection of direct writes. M8.2 implements seat enforcement.

Four workspace browser and API checks passed across phone and desktop, including the displayed Solo capacity for a newly created company. Type checking, targeted lint and the diff check passed.

## M8.2 seat enforcement

Migration 061 is applied locally. Solo hides **Tim i pozivi** in staff navigation and refuses team mutations, including acceptance of an existing copied link. TIM owners see active, reserved and free seats. All seat mutations reuse the organization lock. Reissuing a link reuses the recipient's reservation, and accepting a link or reactivating its recipient converts the reservation to an occupied seat. Scheduling retains its existing scoped roster access. Test workspaces that need collaboration opt in to TIM through a disposable fixture helper. Real plan changes are the next milestone, M8.3.

Twelve selected browser and API cases passed across phone and desktop. The capacity scenario covered competing requests for the last seat, duplicate acceptance, same-email reissue, revocation and reactivation with and without a reservation. Three rollback SQL suites passed, including expiry, copied Solo links and scheduling permissions. Type checking, targeted lint and the diff check passed.

## M8.3 operator plan transitions

Migration 062 is applied locally. The restricted `workspace:plan` CLI supports inspection, preview, and audited apply for upgrades, TIM capacity changes and downgrades. Reductions report the exact blockers and require a device-work review. Member and assignment resolution remains an explicit step for the company owner. Reconnect refreshes the plan version with the current assignment inventory. The command preserves company IDs, visits, report revisions and offline draft attribution. Dedicated operator credentials are provisioned separately. M9.1 is next.

SQL checks passed for operator isolation, replay, blocker reporting and capacity reduction. Separate database transactions exercised races against invitation, acceptance and reactivation. Two browser cases passed at phone and desktop widths, preserving a real issued revision and a local draft through Solo → TIM → Solo and reconnect. Targeted lint, type checking and the diff check passed.

## M9.1 pilot workspace enrollment

Migration 063 is applied locally. **Vodim svoj servis** now requests Solo or TIM and shows pending, approved and declined requests. Approval creates one company, its requested plan and its first owner in a transaction. The old direct creation RPC is disabled, including legacy replays. Existing companies still work and pending applicants can accept employer invitations.

The SQL-only operator CLI is `npm run workspace:enrollment -- pending|approve|decline`. Provision an attributable login with the `hvac_enrollment_operator` role and configure `WORKSPACE_ENROLLMENT_OPERATOR_DATABASE_URL` in the operator environment. The request row records the original decision, login and timestamp. See [BACKEND.md](BACKEND.md#m91-operator-enrollment). M9.2 adds the restricted person and company directory.

Three rollback SQL suites passed for applicant scope, operator permission and audit, original-decision replay, blocked legacy creation, and prior workspace and plan behavior. Fourteen selected phone and desktop browser/API cases passed across the main run and a serial retry. Two desktop checks timed out while submissions were still pending under parallel load and passed on retry. Lint, type checking, CLI inbox inspection and the diff check passed. Confirmation used fictional tokens without live SMTP delivery.

## M9.2 operator directory

Migration 064 is applied locally. The existing enrollment CLI now supports `accounts SEARCH [AFTER_UUID]` and `companies SEARCH [AFTER_UUID]`, using the same restricted operator credential. Search accepts an exact account/company UUID or a literal case-insensitive substring. Results include confirmation, membership roles and state, plan and seat counts, and related request status. The worker is excluded. Operator decisions still use the audited M9.1 commands. See [BACKEND.md](BACKEND.md#m92-operator-directory).

Three rollback SQL suites passed, including worker exclusion, an unconfirmed account, a verified applicant without membership, roles in two companies, cursor pagination and tenant-owner denial. Both CLI lookup modes passed local smoke checks without printing account or company information. M9.3 is the optional operator web console.

## M9.3 private web console

Migration 065 is applied locally. `/operator/sign-in` and `/operator` serve provisioned, verified Auth accounts with no active tenant memberships. Access requires a live AAL2 session with verified TOTP. The console pages through pending requests and decision history, supports the M9.2 directory, and asks for explicit confirmation identifying the applicant, company and plan. Console and CLI share the same decision transaction. Browser decisions attribute the verified Auth UUID. Dedicated operator provisioning is documented in [BACKEND.md](BACKEND.md#m93-private-operator-console).

Both final browser cases passed at phone and desktop widths using real local TOTP enrollment. They covered tenant-owner denial, pre-MFA denial, explicit confirmation, audit, search, history, loss of access after disabling the operator and denial for tenant visits, PDFs and photos. The first phone run identified an inaccessible decision selector label, which was corrected before rerunning. Three rollback SQL suites, targeted lint, type checking and the diff check passed. No permanent operator identity was provisioned. M10.1 is next.

## M10.1 Solo visit start

A Solo owner lands on **Danas** and can start an online visit with **Započni posetu**. The form uses the active register and suggests the current site-local minute and a one-hour slot. The owner can edit both times and opens the existing field form after saving. Empty registers link to customer, site or system setup. Solo advance visits, return visits and recurring plans auto-assign the active owner. TIM retains its role-specific landing and explicit dispatch assignments.

Migration 066 is applied to local development. The start command uses the existing scheduler under the organization lock and stores the start and receipt in one transaction. The same request returns one visit ID, including when two start requests arrive together. M10.2 follows the Solo visit through submission, issuance and the customer link. Staging remains deferred.

Verification passed at 390 px and 1440 px for Solo start, concurrent request replay, advance booking, TIM route denial, role landing and schedule visibility. Rollback SQL covered return booking, recurring assignments, TIM dispatch and cross-company denial. All 16 unit suites, targeted lint, type checking, diff validation and the Webpack production build passed. The default Turbopack build failed when its CSS worker attempted to bind a local port in the execution environment.

## M10.2 Solo report handoff

A server-confirmed Solo submission exposes **Pregledaj i izdaj izveštaj** on the field visit. For offline work, reconnect and wait for the server acknowledgement, then use **Otvori posetu uz vezu**. The server checks the current workspace and owner plan before exposing Solo review. Issuance is explicit and opens **PDF i deljenje** for the immutable revision. The existing worker archives the PDF before staff can create a customer link. There is no schema change. TIM technicians retain field-only permissions.

All six targeted Playwright cases passed across 390 px and 1440 px against local Supabase and Cloudinary. Online and offline Solo visits each produced one locked revision, a customer PDF with four planned systems, three inspected and two open actions, and a guest download. The audit checks matched the field author, photo author, submitter and issuer to the Solo owner. The TIM cases checked the review route and direct issuance denial. The downloaded PDFs contained three A4 pages and the photo appendix. Unit tests, type checking, targeted ESLint and diff validation passed. M11.1 is next.

## M11.1 Online directions

Assigned visits on **Danas** and the online field form show the saved site address and a Google Maps driving link. The link opens in a new tab with no referrer. Missing addresses show a correction link to the site register for office staff. The existing visit authorization controls address visibility.

Both browser widths passed the address-encoding, new-tab and unsaved-input checks. The tests also verified missing addresses and denial for an unrelated technician. Google Maps was intercepted in the browser test. Physical Maps handoff and offline address/copy checks are part of M11.2. All 16 unit checks, TypeScript, targeted ESLint and diff validation passed.

## M11.2 Offline address and Maps handoff

The offline visit reuses the address saved in its existing authorized bundle. The shared address control supports clipboard copy and a selected, read-only field when clipboard access fails. It opens Maps separately from the visit. Account and company changes and assignment withdrawal continue through the existing offline partition checks.

Phone-width and desktop Chromium checks passed for offline address access, clipboard success and fallback, preserved draft, and hidden address after account or company changes and assignment withdrawal. The browser test intercepted Google Maps. Native Android and iOS handoff still needs verification on physical devices. The offline shell build, type checking, targeted ESLint, 16 unit checks and diff validation passed.

The two online directions regression cases also passed at phone and desktop widths. M12.1 is next.

## M12.1 Local team invitation mail

Migration 067 is applied locally. The TIM owner's **Pošalji imejlom** action atomically creates an invitation and a deduplicated mail job. A separate restricted worker reads the live recipient from the invitation and opens the short-lived encrypted envelope to deliver to the loopback test inbox. The existing copy and acceptance flows remain available. See the local inbox and worker configuration in ARCHITECTURE.md.

Both Playwright viewport cases passed with actual Inbucket delivery to two fictional recipients per case, acceptance by an existing and newly confirmed account, harmless anonymous scanner requests, replay deduplication, restricted table access and envelope erasure. TypeScript, targeted ESLint, all 16 unit checks and diff validation passed. M12.2 covers delivery status, recovery and staging.

## M12.2 Invitation mail recovery

Migration 068 is applied to local development. The TIM owner sees SMTP delivery state independently of membership acceptance, can refresh status and can replace the link for copying or email. The server enforces the same seat reservation and a 60-second email cooldown per company and recipient. The worker rechecks the live invitation just before SMTP handoff. Explicit temporary SMTP rejection retries at most twice, permanent rejection fails and ambiguous handoff remains unknown for a manual decision.

Local Inbucket records actual receipt. The authenticated HTTPS SMTP mode requires runtime credentials and a verified sender as documented in ARCHITECTURE.md. Controlled staging inbox receipt, confirmation and acceptance remain pending until staging is available.

The phone and desktop Playwright cases passed with actual local inbox deliveries, wrong-account denial, matching-account acceptance, duplicate request replay, SMTP 451 and 550, a timeout after DATA, cooldown, replacement while capacity was full, and suppression of revoked, replaced, expired and consumed invitations. TypeScript, targeted ESLint, 16 unit checks, SMTP configuration assertions and diff validation passed.

## M13.1 Assigned visit email

Migration 069 is applied locally. With visit dispatch enabled, TIM owners and coordinators can queue a normal visit link to an eligible assignee from schedule detail. The database resolves the verified recipient, and the shared restricted worker sends the minimal email. An assignee using another company is offered the existing guarded company switch. M13.2 covers delivery status, recovery and the release evidence.

Four Playwright cases passed on phone and desktop, covering actual local Inbox dispatch, coordinator authorization, arbitrary recipient and technician denial, repeat operation deduplication, anonymous sign-in, forwarded-link denial, and a two-company switch with an offline draft restored afterward. The existing invitation recovery cases passed against the shared sender. TypeScript, targeted ESLint, 16 unit checks and diff validation passed.

## M13.2 Dispatch status, retry and pilot gate

Migration 070 is applied locally. The schedule shows latest delivery by assignee. The worker uses bounded automatic retries for definite temporary SMTP rejections. Unknown outcomes require an explicit manual retry. Reassignment and cancellation stop stale queued mail, while unchanged assignments retain their queue entries. Both the app/worker flag and explicit database pilot enrollment are required for use.

Both Playwright viewport cases passed with one actual Inbucket delivery each. They checked status, scheduled retry, unknown confirmation, manual retry replay, stale queued cancellation on reassignment and cancellation, denial of forwarded and formerly assigned links, and preservation of visit and membership counts. All 16 unit checks, TypeScript, targeted ESLint and diff validation passed. No existing company was enrolled in the pilot. Controlled staging delivery and pilot approval remain pending.
