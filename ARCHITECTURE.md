# System architecture and deployment

Build a modular Next.js App Router application in TypeScript. Self-host Supabase in Docker for PostgreSQL, Auth and private Storage. PostgreSQL is the system of record. The mobile PWA holds a limited working copy of assigned jobs. Start with one repository, one Next.js application and a small background worker from the same codebase for durable work.

## Runtime boundaries

| Component | Responsibility |
| --- | --- |
| Technician browser | Interactive field forms, offline navigation for downloaded jobs, IndexedDB drafts/photo queue and visible synchronization state. |
| Office browser | Scheduling, import preview, review, report preview and export. |
| Next.js Node.js server | Server-rendered reads, request-scoped auth, validated business commands, scoped public report access and rendering templates. Client Components handle browser-only APIs. |
| Supabase | Auth identities, data API, Postgres constraints and transactions, row-level security (RLS) and private object storage. |
| Background worker | Claims due database jobs, renders issued PDF snapshots into private storage and schedules maintenance occurrences. Run from a dedicated process/container with the same pinned source version. |
| HTTPS reverse proxy | Routes the public app and Supabase API domains to the appropriate service. Keep Studio, SQL and internal service endpoints restricted. |

Use Tailwind CSS for new UI components. The M0 preview retains its existing component CSS; Tailwind utilities are loaded without Preflight to preserve that layout.

Use Cloudinary for image uploads. `CLOUDINARY_NAME`, `CLOUDINARY_API_KEY`, `CLOUDINARY_API_SECRET` and the optional valid `cloudinary://` connection string `CLOUDINARY_URL` are server-only settings in the ignored `.env` file. M3a implements signed authenticated uploads through bounded app Route Handlers; browsers receive neither provider credentials nor signed delivery URLs. Each private image request rechecks current organization/assignment access, then the server fetches through a short-lived signed download request and returns private/no-store bytes. Ordinary public Cloudinary URLs do not enforce organization access. Supabase private Storage remains the target for archived PDFs.

Run `npm run evidence:configure` after migrations to validate/create the application-specific signed `hvac_evidence_v1` preset and provision `EVIDENCE_VERIFICATION_SECRET` alongside its matching private database verifier. The preset requires authenticated delivery, disallows overwrites and limits formats; the app enforces the 8 MiB request/file limit and verifies provider format, dimensions, asset ID/version and actual stored size. Cloudinary may normalize image bytes, so original reservation size and verified provider size are separate. Completion uses a short-lived server HMAC bound to tenant, actor, visit, attachment and verified metadata; direct authenticated API clients cannot self-certify an object. No runtime request uses `DATABASE_URL` or a Supabase service-role key. Inject the Cloudinary settings and verifier into the app runtime, never build arguments; preserve the matching verifier during recovery. The ordinary online photo form retains its selected file in the page; M4d adds durable Blob storage to the downloaded-visit editor.

## Development and production

During development run Next.js directly in WSL and connect to the existing self-hosted Supabase Docker stack. The user supplies the server-only SQL connection as `DATABASE_URL` in `.env`. Read API URLs and keys from the actual stack configuration; do not initialize a separate Supabase CLI stack. Deploy the official pinned self-hosted Supabase Docker Compose distribution on the production VPS.

| Connection | Local default | Production example |
| --- | --- | --- |
| Browser or host Next.js to Supabase API | API gateway URL from the existing Docker stack configuration | Browser uses `https://api.example.rs`; use the public URL for auth flows and redirects. |
| Containerized app/worker to data or storage API | Host app can use the same local URL | `http://api-gw:8000` on the shared Docker network if that service name exists in the pinned Compose file. Using the public URL is also valid. |
| SQL migrations or maintenance | Server-only `DATABASE_URL` from `.env` | Use a dedicated migration connection over the private network, typically `db:5432`. |
| User to Next.js | `http://localhost:3000` | `https://app.example.rs` |

By default, separate Compose projects create separate networks. Attach the required services to an explicitly shared network when using separate projects. Inside a container, `localhost` refers to that container. Testing on a technician's phone also needs reachable app and API URLs; use a trusted HTTPS test address for PWA/service-worker tests.

The optional development mail override is [deploy/supabase-mail.local.yml](deploy/supabase-mail.local.yml). `npm run mail:start` starts the missing local inbox and configures Auth SMTP/redirects without changing database services or disabling confirmation. Its web inbox is bound to localhost port 9000. Keep this separate from production SMTP configuration; see [README.md](README.md).

M3b stores immutable customer snapshots and a durable, uniquely keyed PDF queue row in one database transaction under the caller's session. Preview and issuance share the SQL allowlist and `features/reports/document.tsx` template. M3c provides the dedicated worker/container and private verified PDF archives. Queued issuance does not enable download or guest sharing and adds no new runtime credential or SQL connection to user requests.

## Configuration ownership

- Supabase API configuration: `NEXT_PUBLIC_SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` (preferred for server clients), with `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` also supported and `NEXT_PUBLIC_SUPABASE_ANON_KEY` supported for legacy self-hosted anon JWTs. Never use a service-role key as a client key. M1a uses only server clients with dynamic environment lookup, so the same app image accepts these at runtime. If a browser Supabase client is introduced later, its `NEXT_PUBLIC_*` values must be set before `next build` and its URL must be browser-reachable.
- `APP_URL` is the trusted app origin for auth links and cookie security. Set it explicitly in production (HTTPS, except localhost container smoke tests). Add the exact callback URLs and email templates described in [README.md](README.md) to the existing Supabase Auth configuration.
- Private runtime configuration: `DATABASE_URL` for SQL tooling, optional `SUPABASE_INTERNAL_URL` for server-to-server calls, worker credentials and object-storage settings. Never expose `DATABASE_URL` to client components or browser bundles. Request handlers acting for a user carry the user's authenticated session. Verify identity using the official Supabase SSR flow. Test log-in, invite, token refresh and redirects against the production public origin.
- Document names and placeholders in `.env.example` during implementation. Self-hosted Supabase's infrastructure secrets remain separate from the application's configuration. Keep the service-role/secret key, database passwords and signing material server-only.
- Use secure, private caching defaults for authenticated responses. Cache the application shell separately from account-specific data. A public report token scopes a single revision and receives private, no-store responses.

## Proposed repository layout

~~~
app/                       App Router pages and HTTP Route Handlers
features/                  auth, workspace commands and the development visit preview
components/ui/             reusable field components
lib/supabase/              request-scoped server client and refresh helper
lib/offline/            IndexedDB, mutation queue and conflict handling
src/worker/                 job polling, PDF rendering and recurrence
supabase/migrations/        versioned SQL and access policies
supabase/tests/             database invariants and access tests
scripts/seed.mjs            opt-in fictional identities and two organizations
tests/                     unit, browser and temporary auth fixtures
scripts/                   versioned migration runner and database tests
deploy/                    app image, worker and deployment configuration
~~~

## Release and recovery

The M1a app image uses Node 22.23.1 with a pinned base-image digest, a lockfile install, standalone output and a non-root runtime. `.dockerignore` excludes `.env` files, test artifacts and Git metadata. Inject runtime values with the container environment; no database or Cloudinary credentials are build arguments. Pin Supabase image/Compose versions separately. Build and test the app image before the first VPS deployment. Apply reviewed migrations to a staging copy before production. For a live schema transition, expand first, release compatible code, backfill if required, then remove obsolete fields in a later migration. Roll back app and worker together to a schema-compatible version.

Persist PostgreSQL and storage files or an S3-compatible backing store across container replacement. Back up the database, file objects and recovery configuration off the VPS. Run a restore drill with a private photo and archived PDF. Log request, operation and revision IDs, job attempts, sync conflicts and render failures. Exclude report tokens, credentials, contact details and photo contents from logs.

References: [Next.js self-hosting](https://nextjs.org/docs/app/guides/self-hosting), [Next.js environment variables](https://nextjs.org/docs/app/guides/environment-variables), [Supabase local development](https://supabase.com/docs/guides/local-development/cli/getting-started), [Supabase self-hosting](https://supabase.com/docs/guides/self-hosting/docker), [Compose networking](https://docs.docker.com/compose/how-tos/networking/).

### M3c worker runtime

`Dockerfile.worker` / `compose.worker.yml` run a separate non-root Node/Chromium consumer with pinned dependencies. Its dedicated verified Auth identity has no workspace memberships or SQL/service-role credentials. Cloudinary credentials stay server-side. The worker renders only frozen DTO/evidence references through the shared template, embedding bundled fonts and bounded photo derivatives while blocking browser network requests.

A write-once digest/size/renderer manifest precedes upload to a fixed private path. Recovery verifies and completes an existing object instead of overwriting bytes. Storage administration remains tooling-only via the guarded local Docker owner connection or an explicit admin URL. Test cleanup uses a separate operator client; neither helper enters runtime. See README for setup, container networking, shutdown and verification.

### M3d guest boundary

Guest routes use only the public Supabase client key and the raw per-request capability. They never reuse staff cookies or worker credentials. PostgreSQL hashes the token and authorizes the exact ready revision; private Storage repeats that authorization from a request header, allowing file GET only. The app proxies digest-verified PDF bytes and approved, bounded photo derivatives with no-store/no-referrer/noindex responses and rechecks permission after upstream fetches. No signed file URLs or elevated runtime credentials are needed. The installed Storage logger's header allowlist excludes the capability header; keep reverse-proxy and monitoring redaction aligned when deploying/upgrading. M3e adds explicit revision/link-bound receipts through the same capability boundary, without additional runtime credentials.

### M3e receipt boundary

The guest receipt endpoint uses the existing anonymous capability client and an append-only database command. It adds no privileged key, SQL connection, background job or notification. Receipt identity, consent version, exact link/revision and time are durable, while the original PDF stays immutable. Office receipt reads use the staff session and active organization authorization. Keep guest POST bodies and token-bearing paths out of request/APM logs; the request stores only the recipient fields needed for the operational receipt, with no fingerprint/IP collection.

### M3f versioned amendment rendering

Amendments are database transactions under the current office session; they do not reopen field writes or add elevated runtime credentials. Stable private item bindings join corrected operational findings to the predecessor's frozen identity/evidence. The existing worker supports v1 and v2 snapshots, with a renderer ID derived from the recorded template version. V2 adds correction reason/predecessor text; v1 output and archived bytes remain independently recoverable. Release the updated worker alongside the app before enabling v2 jobs. The fixed-path/digest protocol is unchanged for each revision.

### M3g action-state rendering compatibility

Office action commands use the same session-scoped Supabase boundary as scheduling; no new elevated runtime key or provider is introduced. New customer DTOs carry `actionStateVersion: 1`; the worker pins their renderer to `chromium-1255/2`, while legacy snapshots retain `chromium-1255/1`. Build/restart the worker alongside this release so new report jobs use the matching mapper/template contract. See [REPORTS.md](REPORTS.md).

### M4a public PWA shell and private working copies

`app/manifest.ts` supplies the install manifest/icons and starts at Today. `scripts/build-offline-shell.mjs` hashes the explicit public asset manifest plus worker template, then generates ignored `public/sw.js` and `public/offline/shell-version.json`. Dev, build, type-check and browser-test hooks prepare those files without additional dependencies or environment variables. Shell readiness checks both the semantic version and content revision, preventing a new release from accepting an older cached shell. Deploy the generated public directory alongside the matching Next standalone build.

The service worker caches only the public files named in `features/offline/shell-assets.json`, under `teren-shell-v<version>-<revision>`. It never caches authenticated HTML, RSC, API responses, Auth, guest reports, PDFs or photos. Native navigation to Today/one field visit uses no-store network reads with a bounded fallback to the data-free shell. A complete new shell installs and waits for existing clients to close before activation removes prior shell caches; IndexedDB is untouched by shell activation.

The standalone shell uses a small static stylesheet so offline startup is independent of authenticated Next documents and their runtime chunks. Next controls retain the shared app/Tailwind components. Both viewers share the same browser storage implementation. Private visit snapshots and the active user/organization binding live only in IndexedDB; identity epochs and transition markers keep account/workspace changes isolated. See [FRONTEND.md](FRONTEND.md) and [BACKEND.md](BACKEND.md) for download and durable-draft boundaries. Physical-phone HTTPS/PWA storage and upgrade testing remains the M4f gate.

M4b compiles a standalone React editor and the shared typed IndexedDB module using the pinned development dependency `esbuild`. `npm run offline:build` generates `public/offline/v2/app.js`, `storage.js`, worker and revision metadata; generated outputs are ignored. The shell whitelist now contains nine public assets, including legacy v1 HTML/storage entry shims and existing icons. Version 2 shell activation leaves private IndexedDB records intact; opening the database upgrades schema 1 to 2 without deleting downloads. Normal dev/build/typecheck/e2e scripts prepare these assets. Deploy the generated public directory with the Next output. No private environment variables or auth/session responses enter these bundles/caches.

M4c adds an authenticated foreground replay endpoint and a private database receipt table (migration 038). The same request-scoped Supabase session executes both replay authorization and ordinary visit commands. Device schema 3 upgrades prior bundles/drafts without deletion and adds durable submissions. The public shell remains version 2 with a new content revision and the same nine public assets; sync bodies, responses and receipts never enter its Cache Storage whitelist. Foreground reconnect/manual sync has bounded request sizes and retry delays; it does not depend on service-worker background sync. No new environment variables or packages are required.

M4d upgrades device storage to schema 4 with a private partitioned photo outbox and migration 039 with private photo-phase receipts. Offline transport reuses M3a provider helpers and database commands; Cloudinary/API secrets and completion attestations remain server-side. New requests reauthorize and obtain fresh upload/verification credentials. The same nine public shell assets gain a content revision; image blobs and private responses never enter the service-worker cache. Offline-shell CSP permits local `blob:` image previews, which are revoked on view cleanup. No new packages or environment variables are needed. Foreground-only retry and physical-device lifecycle limitations remain documented in [FRONTEND.md](FRONTEND.md).

M4e uses migration 040 for assigned recovery snapshots and audited reviewed replacements, and device schema 5 for locked source copies/recovery history. Current Supabase sessions still execute every runtime RPC; no privileged SQL credential participates. Session/assignment verification releases only operations authorized for the same user/workspace. Existing worker/PDF/guest boundaries are unchanged. The nine public shell assets gain a content revision; comparisons, drafts and retained Blobs never enter Cache Storage. An online staff view updates an existing service-worker registration without forcing a reload of unsaved forms. No new credentials/packages are required; reopen the downloaded editor for the updated recovery UI. M4f implements lifecycle controls; its physical-device acceptance remains pending.


M4f keeps device schema 5, public shell version 2 and the nine-asset allowlist. Worker updates wait without `skipWaiting`; a running editor keeps its matching cached code until all clients close. Activation never clears private stores. Deploy the complete generated public directory together; do not mix revisions or ask technicians to clear browser storage during upgrades. Auth/workspace controls and the standalone shell share one lifecycle dialog and transactional cleanup logic. No new credential, database migration or background worker is required. Tailwind now uses the pinned `@tailwindcss/postcss` plugin through standard `postcss.config.mjs`, replacing the compiler-specific loader so both build engines emit the same utilities. The physical HTTPS/PWA, camera and storage-eviction gate remains pending; see [OFFLINE_VALIDATION.md](OFFLINE_VALIDATION.md).


M5a uses caller-scoped Supabase RPCs and additive migrations 041–042 for register maintenance and assignment-scoped equipment history. No runtime credential, storage provider, worker change or package is required. History remains an authenticated online read and is excluded from service-worker caching. Deploy migrations before the application; archived parent checks also protect direct command calls. Existing issued artifacts and offline replay identities are preserved. See [DATABASE.md](DATABASE.md), [BACKEND.md](BACKEND.md) and [FRONTEND.md](FRONTEND.md).


M5b adds migrations 043–044 and caller-scoped scheduling RPCs for bounded calendar reads and versioned commands. Cancellation is a retained lifecycle state; no cleanup job destroys recorded work or provider objects. Office history remains online-only. Existing public-shell asset boundaries are unchanged; the shared status label adds a content revision without caching office schedule data. No new dependency or environment variable is required. See [DATABASE.md](DATABASE.md) and [BACKEND.md](BACKEND.md).

M5c import preview runs bounded CSV/XLSX parsing inside authenticated Next.js Server Actions, then delegates validation/matching/persistence to caller-scoped SQL RPCs (migrations 045–048). ZIP/XML dependencies are pinned as `fflate@0.8.3` and `saxes@6.0.0`; no spreadsheet formula engine, provider upload, worker, runtime secret or environment variable is introduced. The 512 KiB upload stays within the existing Server Action request-body limit. Only parsed grids and their digests are retained in private database tables; no original binary file or public storage URL is stored. Apply remains M5d.

M5d adds migration 049 for private immutable application/replay records, a shared private SQL evaluator and caller-scoped atomic apply. Deploy the migration before the application. It preserves the M5c upload/parser limits and adds no package, runtime secret, configuration, storage provider or worker. Confirmation runs online through the existing authenticated Server Action/DAL boundary; SQL independently authorizes and validates, with no migration/service-role credential in requests. Existing public-shell cache boundaries remain unchanged.

M5e adds migration 050 for maintenance configuration, coverage/team relationships, office RLS, private audit/replay and a shared SQL recurrence calculator. Apply the migration before deploying the three authenticated `/maintenance` routes. Draft preview and saved-plan reads use the caller's Supabase session, never migration credentials. No package, environment variable, worker process, generator job or public-shell asset is added. M5f must reuse the calculator's resolved instants/intended dates; one-off scheduling's overlap default differs and must not override recurrence's earlier instant. Existing visit/report/archive/cache boundaries are preserved.

M5f adds migration 051 for recurrence queue/receipts, an immutable occurrence ledger and shared visit creation. Deploy migrations before the web/worker update. The existing dedicated `report-worker` process/container now also ticks bounded due plans and consumes recurrence jobs, using its existing verified Auth identity and environment. No new service, provider, package or credential is needed. `src/worker/maintenance.ts` is copied by the existing worker Dockerfile's source-directory copy. Rebuild/restart that worker to load the new loop; the web server only enqueues and reads state. Normal polling remains two seconds, per-plan scanning is daily, and the existing health-file path/lease recovery model is retained. `npm run worker:maintenance` supports a maintenance-only consumer; plan/revision filters isolate operational verification. No authenticated response, queue payload or source-plan metadata is added to public service-worker caches.

M5g adds migration 052's read-only, caller-scoped office work queue and private projection. The Next server DAL reads through the signed-in office session; no new process, provider, environment setting or database credential is introduced. Existing return-booking, generation, report and offline boundaries remain authoritative.

M5h adds migration 053's private billing state/audit and caller-scoped handover read/command RPCs. The existing Next server/session boundary handles both office queues and the versioned marker. No new provider, worker process, environment setting or invoice service is added; guest receipt, immutable PDF and offline boundaries are unchanged.

M5i adds migration 054's owner-only scoped read RPC and a Next.js private CSV/ZIP download route. Each download serializes one bounded statement-consistent dataset snapshot in memory, using the existing `fflate` dependency. No database/provider credentials enter the browser, and no exported files, object-storage URLs, jobs, new service or runtime configuration are persisted. Core exports do not replace database/evidence/PDF backup and restore procedures.


### M6a local preparation (pending)

The owner has no staging VPS and requested local feasibility assessment first. [Local review](deploy/staging/LOCAL_REVIEW.md) records completed image builds and the proposed isolated local sequence. Draft deployment files do not complete M6a or alter the existing development stack. `SUPABASE_INTERNAL_URL`, when set, now overrides the server/worker API transport while `NEXT_PUBLIC_SUPABASE_URL` remains the configured public endpoint; never inject either SQL migration credentials or the service-role key into runtime clients. Docker app builds explicitly use the verified Webpack compiler. Private staging env files/generated artifacts are excluded from Git and Docker build context. Public HTTPS, external mail, isolated persistence/replacement and release/rollback acceptance remain pending.

### External SMTP from development

`npm run mail:external:check` validates the existing Supabase project's SMTP settings and app origin without side effects. `npm run mail:external` replaces the known development capture override and recreates only Auth with external SMTP, exact application redirects and email confirmation enabled. SMTP credentials belong in the private Supabase project `.env`; they are not Next public settings or worker secrets. No test email is sent by provisioning. The local `mail:start` command explicitly returns to capture mode. See [deploy/SMTP.md](deploy/SMTP.md) for provider setup, localhost/PKCE limitations and actual verification status.

### UX14 search and social metadata

`features/public-site/metadata.ts` derives canonical/social base URLs from validated `APP_URL` when building the public home/demo metadata. Next config inlines the derived public `NEXT_PUBLIC_SITE_ORIGIN` value so prerendered and streamed tags agree even when an isolated test server uses a different runtime APP_URL. No extra .env key is required. The Docker builder accepts public `--build-arg APP_URL=…` and defaults to loopback for local image checks; the runner still receives APP_URL separately. Build the final image with the verified public HTTPS origin; changing only runtime APP_URL does not rewrite prerendered metadata. This adds a public build input, not a secret or a new deployment. Local canonical URLs are not evidence of publication readiness. Private/auth/capability pages inherit noindex metadata and/or existing private delivery headers; robots.txt is an explicit public crawl allowlist, not authorization. The offline shell keeps major version 2 and schema 5; added noindex HTML changes its content revision through the existing build without forcing activation or clearing stored work. Staging remains deferred under the launch plan.

## Planned pilot operation and mail

Keep the application and existing self-hosted Supabase stack. M9 introduces operator-only directory and enrollment commands on a restricted management host. Give the command a dedicated least-privileged credential and an attributable operator identity. Its database interface exposes only enrollment metadata, plan transitions and decision audit. Do not grant Auth-admin listing or service-role secrets to the Next.js tenant runtime. If the optional web console ships, give its server entry points separate operator authentication, MFA and the same narrow commands. Keep the operator directory out of PWA caches.

Supabase Auth continues sending confirmation and recovery mail. M12 adds an **application** transactional sender for team invites. Configure a verified sender, external HTTPS app origin, runtime-only provider credentials and token-envelope key; the auth SMTP configuration alone does not send application mail. Reuse the worker/lease pattern with mail-specific privileges. Exercise the job against the local test inbox, then a controlled staging recipient. Record queue age and failed/unknown counts without logging message contents. Disable external sending in restored/test stacks. The same sender can later deliver M13 authenticated assignment links.

M11 opens Google Maps only after the user taps an external directions link. It requires no Maps SDK, location permission in this app, API key or billing configuration. [Google Maps URLs](https://developers.google.com/maps/documentation/urls/get-started)

### M9.1 pilot enrollment operation

The enrollment CLI connects through a management database login with `hvac_enrollment_operator` membership. This role can execute only the enrollment inbox and decision functions in the operator schema. The application continues using caller-scoped Supabase requests. Keep `WORKSPACE_ENROLLMENT_OPERATOR_DATABASE_URL` in the operator environment. Existing production provisioning and SMTP deployment checks remain separate.

### M9.3 web console boundary

The console uses a separate operator sign-in route and a private allowlist of dedicated Supabase Auth accounts. Every directory or decision RPC checks the live allowlist, current AAL2 Auth session and verified TOTP factor. An active tenant member or the report worker cannot use the console. The web process uses the ordinary caller-key Supabase client and receives no management database credentials. Operator routes return private no-store responses, and directory search terms are submitted through Server Actions rather than URLs. The service worker's private data rules still apply.

### M12.1 local invitation sender

Start the separate inbox with `docker compose -p teren-invitation-mail -f deploy/invitation-mail.local.yml up -d`. SMTP binds to loopback on port 2525 and the inbox is at `http://127.0.0.1:9001`. This job does not change the Auth SMTP configuration. Set `INVITATION_MAIL_MODE=local` and the same 32-byte hex `INVITATION_MAIL_ENVELOPE_KEY` in the app and worker environments. Generate the key with `openssl rand -hex 32`. Configure the worker's `INVITATION_MAIL_DATABASE_URL` with a dedicated login granted only `hvac_invitation_sender`. Set `APP_URL` to the actual local application origin in both processes. Restart the app and run `npm run worker:invitations`. The M12.1 worker accepts loopback SMTP and app origins for local inbox testing. Keep the key and database credentials outside source control.

Provision the sender login from a database administrator session. In `psql`, use `CREATE ROLE teren_invitation_sender LOGIN;`, `\password teren_invitation_sender`, and `GRANT hvac_invitation_sender TO teren_invitation_sender;`. Use that login and password in the worker database URL, adding the tenant suffix if the local pooler requires it. Give the app only the envelope key and mail mode.

### M12.2 invitation delivery configuration

For an HTTPS deployment, set `INVITATION_MAIL_MODE=smtp` and an explicit public HTTPS `APP_URL` in the app and worker. Share a runtime-only `INVITATION_MAIL_ENVELOPE_KEY` between those two processes. Give the worker a dedicated `INVITATION_MAIL_DATABASE_URL`, `INVITATION_SMTP_HOST`, `INVITATION_SMTP_PORT`, `INVITATION_SMTP_USER`, `INVITATION_SMTP_PASSWORD` and a verified `INVITATION_SMTP_FROM` address. The SMTP transport requires encryption via implicit TLS on port 465 or STARTTLS on other ports. Keep the mode unset where sending should be disabled. Restart both processes after configuration. Supabase Auth mail uses its own settings.

An SMTP acceptance is the relay's answer. Before release, separately confirm receipt in a controlled staging inbox, follow the link, confirm the matching account and accept the invitation. Local recovery tests use only loopback relays. Staging inbox delivery still requires a staging origin and authorized recipient.

### M13.1 Visit dispatch

Set `VISIT_DISPATCH_MAIL_ENABLED=true` in the app and the existing `worker:invitations` process to enable optional TIM dispatch on that deployment. It shares the M12 relay and inbox configuration. The visit-dispatch queue has no invitation token or secret link. Leave the flag unset on deployments that do not use it.

### M13.2 Pilot enrollment and release evidence

Enable `VISIT_DISPATCH_MAIL_ENABLED=true` in the app and shared worker only for deployments participating in the pilot. For each TIM company with a documented missed-dispatch case, insert its ID into `hvac_private.visit_dispatch_pilots` from an administrator connection. Remove that row to stop new sends and suppress jobs still waiting for dispatch. A send already handed to SMTP can finish independently. Installation does not enroll existing companies. Local browser and SMTP evidence belongs in PROJECT_STATE.md. Review that evidence and confirm staging delivery before a pilot release.

The enrollment command is `INSERT INTO hvac_private.visit_dispatch_pilots (organization_id) VALUES ('ORG_UUID') ON CONFLICT DO NOTHING;`. To disable that company, delete its row by organization ID. Keep the global flag unset in restored environments and record the approved company and missed-dispatch scenario before enrollment.
