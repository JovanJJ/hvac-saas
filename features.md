# Application usage and page guide

This guide describes the implemented application. UI labels are Serbian Latin; explanations are English. See [SPEC.md](SPEC.md) for product scope and [UI_UX_LAUNCH.md](UI_UX_LAUNCH.md) for remaining launch checks. Staging, physical-device acceptance and operator/legal publication checks remain separate from implemented features.

## Access today and planned changes (3 December 2026)

Email verification creates a personal identity. A verified user can request a workspace. Operator approval provisions the company and grants the applicant ownership of that company. An employee who accepts the employer's invitation gets the role on that invitation. The team form defaults to technician and also offers coordinator. When diagnosing unexpected access, compare the selected company and the member's role in that company. Access to the employer's office records as a technician in that same company is a defect.

A Solo owner starts and performs a visit from **Danas**. The scheduler assigns the Solo owner automatically. TIM owners can copy team invitations within their authorized capacity. Email delivery for team invitations and the directions button are planned. See [the product rules](SPEC.md#workspace-plans-and-permissions) and [the implementation prompts](DEVELOPMENT_GUIDE.md#7-access-packages-and-field-delivery).

## Start with the business workflow

1. Register at `/sign-up`, confirm your email, sign in and choose **Vodim svoj servis** to request a company workspace and select Solo or TIM. Open it after operator approval. If invited as an employee, reopen the invitation or choose **Pridružujem se timu** for joining instructions.
2. In **Klijenti**, create the customer. In **Lokacije**, create their site, address and time zone. In **Sistemi**, add the equipment at that site. Alternatively, import a reviewed equipment spreadsheet after creating the customer and site.
3. In a TIM workspace, open **Tim i pozivi** to invite colleagues and have them accept the invitation using the matching confirmed email account. Registration alone does not assign visits.
4. In Solo, use **Danas → Započni posetu** for immediate work or **Zakaži posetu** for a future appointment. Select the site, systems and local time. TIM dispatch also selects the assignees.
5. The assigned technician opens **Danas**, opens the visit and records an outcome for every planned system, with work, findings, readings, parts, photos and any next action. Before going offline, download the visit and verify it is ready on that device.
6. Review the visit summary, resolve validation errors and submit it to the office. Offline work must synchronize successfully before the office can receive it.
7. Solo owners can open **Pregledaj i izdaj izveštaj** from the submitted visit. TIM office staff open the visit from **Kancelarija**. Check the findings and customer preview, then explicitly issue the report. In **PDF i deljenje**, wait for the PDF to be ready before downloading it or creating a customer link.
8. Send that link to the customer's site manager or representative. They can read/download the exact revision and optionally confirm receipt without a staff account.
9. Use **Sledeće radnje** for quotes, repairs and return visits. Use **Potvrde i naplata** to track missing receipts and record an internal billing check. Recurring plans prepare future scheduled visits separately.

The record hierarchy is **workspace → customer → site → system → visit item**. A visit is one attendance at one site; its items hold independent results for the selected systems. A component is an indoor/outdoor unit belonging to a stable system. A report revision is a frozen customer document, not the live equipment register.

## Roles and access

| Role | Intended use |
| --- | --- |
| Owner | Creates/manages the workspace and team, performs office work, exports data and can do assigned fieldwork. |
| Coordinator | Manages the register, scheduling, imports, maintenance and office review/sharing. Does not manage team membership or owner exports. |
| Technician | Opens assigned visits, records and submits fieldwork, and reads permitted history for assigned systems. Does not browse the entire register or office queues. |
| Customer recipient | Opens a scoped customer report link. Does not need to register or join the team. |

All staff work belongs to the currently selected company. If a technician sees **Nema zakazanih poseta**, check the active company, accepted membership, visit date and assigned team. **Danas** shows visits assigned for today in each site's time zone; future visits are not today's work.

## Public and account pages

| Page | What to do there |
| --- | --- |
| `/` — public home | Read how the service works, pricing assumptions and FAQs, open the fictional PDF example, request a demo, register or sign in. Mobile navigation includes registration. Public illustrations are fictional examples, not database records. |
| `/demo` — demonstration request | Enter the requested contact/business details and explicitly submit a demo request. This does not create a staff account, book a visit or enroll a paid subscription. |
| `/sign-up` — registration | Create an email/password account. Follow the confirmation email before using protected staff pages. Delivery uses the configured Supabase Auth SMTP provider. |
| `/sign-in` — sign-in | Sign in with a confirmed account. Solo owners and technicians land in **Danas**. TIM owners and coordinators land in **Kancelarija**. Accounts without membership go to onboarding. |
| `/forgot-password` | Request a password recovery email. |
| `/reset-password` | Set a new password using an authorized recovery session. |
| `/onboarding` | Choose **Vodim svoj servis** to request a company and select Solo or TIM. Return to see **Čeka odobrenje**, **Odobren** or **Odbijen**. Choose **Pridružujem se timu** for invitation instructions. An approved company starts with an empty register. |
| `/account` | See your active company memberships, select the company you want to work in and access account/session controls. Company selection does not grant extra permissions. |
| `/invite/[token]` | Accept a still-valid team invitation using the invited confirmed email account. Existing accounts sign in; new users register/confirm first. Accepting does not automatically assign a visit. |
| `/settings/workspace` | Owner reviews/edits the company name and time zone. Company identity changes affect future work, not previously issued report snapshots. The owner can also see the company plan and authorized seat limit under **Plan firme**. |
| `/settings/team` | TIM owners can see active members, reserved seats and free seats. Invite a technician or explicitly select coordinator. To make an active member a co-owner, open **Dodeli vlasništvo** on their card and confirm. Replace a blocked legacy owner invite with a staff invite, then promote the member after they join. |
| `/privatnost`, `/uslovi` | Read the legal drafts in the permitted development context. Unapproved legal content remains unavailable in production until publication requirements are met. |
| `/preview` | Development-only, resettable fictional journey for RN-2026-0142. Not accessible in a production build and not connected to the real register. |

Authentication callbacks are handled by the application; they are not normal navigation pages. Email links must use the configured reachable app origin. `localhost` on a phone means the phone itself.

## Register pages

| Page | Functionality |
| --- | --- |
| `/customers` — **Klijenti** | Search/list customers and add a customer with its contact details. Open a card to inspect related records. |
| `/customers/[id]` | View/edit the customer, archive/restore it and open/add related sites. Archiving preserves history; it is not deletion. |
| `/sites` — **Lokacije** | Search/list sites and add a site under an existing customer. Set a meaningful site code, name, address, time zone, optional site contact and internal access notes. |
| `/sites/[id]` | View/edit/archive/restore a site, browse its systems and start site-scoped equipment or visit creation. A site contact takes precedence over the customer contact for future report preparation when supplied. Internal access notes are not customer report content. |
| `/systems` — **Sistemi** | Search equipment by identifiers such as site, room, code or serial, include archived records when needed, and add systems to active sites. |
| `/systems/[id]` | View/edit/archive/restore the stable system, manage its components and read **Servisna istorija**. Assigned technicians see the authorized history view without register edit controls. |

**Uredi komponentu** corrects the current physical component's details. **Zameni komponentu** represents replacement with a different physical unit: the old component remains archived with its model/serial and a new linked component is created. The system ID and prior visit history remain intact.

Issued reports preserve the equipment/customer/site information captured at issuance. Editing the live register does not rewrite those reports or their archived PDFs.

## Schedule and field pages

| Page | Functionality |
| --- | --- |
| `/schedule` — **Raspored** | Browse scheduled visits by selected date in day/week view. Move between periods and filter by site/team member. Enable cancelled visits explicitly when needed. The week runs Monday–Sunday; each visit displays the site's time zone. |
| `/visits/new` | Create a one-off maintenance, repair or installation visit. Choose one site, its systems and local start/end. In Solo, the visit is assigned to the owner. In TIM, choose the assigned team. Creating equipment does not itself schedule attendance. |
| `/schedule/[id]` | Inspect assignment/schedule history. Before submission, office staff can reschedule, reassign or cancel with a reason. Submitted/issued/cancelled visits are read-only here. Reassignment removes the former technician's server access; cancellation preserves recorded work. |
| `/today` — **Danas** | Today's assigned fieldwork and device download controls, plus a link to visits already downloaded on this device. Open a visit and prepare it for offline use. Solo owners can choose **Započni posetu** while online, select an active site and its systems, adjust the suggested one-hour slot and open the field form immediately. If the register is empty, follow the link to add the first required record and return to **Danas**. |
| `/visits/[visitId]` | Record each system's result, work, findings, no-access reason, readings, materials, photos and follow-up. Add an existing site system encountered during the work when permitted. Review validation and the summary before office submission. Submitted/issued work becomes read-only. |
| `/systems/[id]` from a visit | Read authorized component/service history online to understand earlier findings. It does not grant access to unrelated visits or the full register. |
| `/visits/[visitId]/preview` | Office customer-report preview of the current unissued data. Check what the customer will see before issuance. A preview is not an archived issued PDF. |
| `/visits/[visitId]/review` | Office review of submitted fieldwork, including findings/evidence, follow-up ownership and customer output. Issue the first immutable revision when the required data is complete. |

Every planned system needs an explicit outcome. A pending item blocks handover. Work inspected successfully or needing repair counts as inspected; **Bez pristupa** records why inspection could not happen. Follow-ups require the relevant responsible active member and deadline. A measured zero is different from an unmeasured value.

For the four-system example, two serviced systems, one requiring repair and one without access produce **4 planned / 3 inspected / 2 open actions** when the latter two have open follow-ups.

### Offline operation and synchronization

1. While online, sign in, open **Danas**, download the assigned visit and verify download readiness. Use a trusted HTTPS origin for phone PWA/service-worker testing; plain LAN HTTP is insufficient for the full offline journey.
2. Open the downloaded visit through the installed/cached offline shell. Save findings and photos locally. Drafts and queued photo Blobs are stored on this browser/device, not yet in the office database.
3. Resolve pending outcomes, missing follow-up owners/deadlines and photo issues. **Pripremi predaju kancelariji** prepares a valid handover for synchronization; it does not bypass validation or an unavailable connection.
4. Reconnect and keep the app open. Foreground reconnection can resume synchronization; **Sinhronizuj sada** explicitly retries queued work. Check that operations/photos and the queued submission are acknowledged before treating the visit as delivered.
5. If a server version changed, use the comparison/reconciliation controls to review retained local work against current server data. An acknowledged save followed by another ordinary edit does not inherently require manual conflict resolution. Competing edits, rescheduling or other server changes can make a local baseline stale.

Expired sessions, removed assignments or a changed company/account can lock retained local data until access is revalidated. The lifecycle controls distinguish keeping work, synchronizing it and explicitly discarding it. Do not clear browser data or remove a download containing unsent work without accepting its loss. A downloaded visit is a working copy, not a backup. Guest documents are not added to the offline cache.

## Office reports and continued work

| Page | Functionality |
| --- | --- |
| `/office` — **Kancelarija** | Operational overview: find visits needing office review, report preparation and continued work. Open the exact visit/revision rather than re-entering technician findings. |
| `/office/reports/[revisionId]` | Read one frozen revision and its history, monitor PDF generation, retry failed rendering, preview/download the archived PDF, create/revoke ready-report links and inspect explicit receipts. On the latest eligible revision, **Ispravi izveštaj** opens the amendment form. |
| `/office/actions` — **Sledeće radnje** | Track live actions from findings, upcoming maintenance and return appointments. Filter by dates, site, responsible member and state. It is a work queue, not a list of all completed field visits. |
| `/office/actions/[actionId]` | Inspect the source finding, assign responsibility/deadline, record explicit completion and arrange a linked return visit where applicable. Booking a return appointment does not automatically complete its source action. |
| `/office/handover` — **Potvrde i naplata** | Separate queues for revisions missing explicit receipt and visits requiring an internal billing check. Adjust the date/state filters and latest/all-revision selection to find the intended records. |
| `/office/handover/[visitId]` | Review visit/report/receipt context and record or clear billing readiness with an internal note. Later operational changes can require another check. |

**Issuance and amendments:** issuance freezes the customer snapshot and queues PDF generation. The report worker must run before the PDF becomes ready. An amendment requires a customer-visible reason and an actual operational correction, previews the complete replacement and creates revision N+1. Earlier PDFs, receipts and links retain their original revision; the new revision needs its own sharing decision. Updating live actions or register details does not silently amend a report.

**Sharing:** create an expiring link only after the PDF is ready, copy it and send it to the customer's representative. Revocation prevents later access through that link, but cannot recall a file already downloaded. Creating another link does not revoke earlier links automatically.

**Receipt and billing:** opening/downloading a report is not receipt confirmation. A receipt confirms delivery of that specific revision only; it does not approve a quote, repair, expense or invoice. The internal billing note/readiness flag is a separate organizational record. After that check, the business continues quotation/invoicing through its own agreed process; the app does not issue tax invoices, charge a card or automatically email an invoice.

## Maintenance plans

| Page | Functionality |
| --- | --- |
| `/maintenance` — **Planovi održavanja** | List/filter active or paused plans and open or create a plan. |
| `/maintenance/new` | Choose a site, recurring local anchor date/time, interval in months, duration, covered systems and team. Preview dates and save the plan. |
| `/maintenance/[id]` | Inspect/edit/pause/resume the saved plan, preview recurrence dates, request visit preparation, refresh processing status and open generated visits/schedule links. Plan changes preserve existing visits and their findings/reports. |

A plan is a recurrence rule; a generated visit is an actual scheduled attendance. The six-date preview can span years when the interval is six months. It does not mean every displayed date has already been created as a visit.

An active plan automatically requests preparation for the next 90 days. The manual **Priprema ponavljajućih poseta** range can cover up to 90 days within the next year. The maintenance worker materializes the rule's dates inside that range; it does not search for a technician's free slot or choose a new interval. **Poslednji zahtevi za pripremu** shows processing attempts and counts. **Pokušaj 1/3** means the first of up to three processing attempts, not three service visits. Repeated requests reuse existing occurrences instead of creating duplicates.

**Posete plana** contains the attendance records that actually exist. Open their schedule links or select their dates in **Raspored**. A visit outside the displayed schedule day/week will not appear in that view.

For local operation, run `npm run worker:reports` for the configured combined PDF/maintenance worker, or `npm run worker:maintenance` for maintenance-only execution. These require the existing worker configuration and running Supabase stack. A stopped worker leaves queued requests pending; **Osveži rezultat pripreme** only refreshes the result.

## Importing spreadsheets

| Page | Functionality |
| --- | --- |
| `/imports` — **Uvoz opreme** | Upload CSV/XLSX, inspect sample rows and map source column headings to application fields. Create a saved preview without modifying the register. |
| `/imports/[id]` | Review new/matched/invalid rows, resolve supported matching choices, check proposed changes and explicitly confirm/apply the exact valid preview. Application results remain available for the batch. |

In **Mapiranje kolona**, each application field has a selector populated from the uploaded file's column headings. Select which source column contains that field. The controls do not represent row values or fixed column positions.

Customers and sites must already exist; import does not invent them. Site codes resolve within the company, and system codes resolve within that site. Valid unmatched systems can be created; matched systems can receive the reviewed supported metadata changes while retaining their IDs. Fix blocking row errors before applying. When file contents or mapping must change, create a new preview as instructed. Reapplying an accepted operation does not duplicate systems.

Google Sheets is suitable for preparing data: export/download CSV or XLSX, then upload it here. There is no live Google Sheets synchronization. Use meaningful site/system codes and verify delimiter/header selection. Full internal exports are not automatically a round-trip import format.

## Exporting records

`/settings/exports` is owner-only. Select the scope and datasets: **Klijenti**, **Lokacije**, **Sistemi**, **Komponente sistema**, **Posete**, **Sistemi po poseti i nalazi**. One dataset downloads as CSV; multiple datasets include a ZIP and snapshot manifest. These are internal extracts and may include internal operational information.

For spreadsheet analysis, keep IDs as text and relate the files in this order: customers → sites → systems → units; visits relate to sites, and visit items relate to both visits and systems. The repeated `organization_id`, `customer_id`, `site_id`, `system_id` and `visit_id` columns explain the relationships. Do not replace IDs with row numbers or assume identical names identify the same record. PDF archives and private images are obtained separately through their authorized flows; CSV export is not a complete disaster-recovery backup.

## Starting again after the development-data cleanup

The requested cleanup removes human accounts and their sessions, companies/memberships/invitations, register records, visits/findings/actions, import/maintenance history, report revisions/links/receipts, private application photos and archived PDFs. Schema, migration history, policies, the evidence verifier, storage bucket and the dedicated internal worker identity/configuration are retained so the app remains usable. That worker is not a technician or a member of a company.

Register a new owner and confirm the email, then follow the initial workflow above. Old human credentials, invitations and customer links no longer work. The fictional static public illustrations/PDF and development-only preview remain part of the application assets; they are not live test records.

Server cleanup cannot remotely erase offline drafts or downloaded files on a phone/computer. On every browser used for old testing, clear this app origin's site data (including IndexedDB, Cache Storage and cookies), and remove old downloaded PDFs/photos separately. Clearing site data permanently removes unsent local work. Reopen the app and sign in with the newly created account afterward. No database seed is required for normal use; running the optional development seed/tests later can recreate fictional accounts.
