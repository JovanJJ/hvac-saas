# Product specification: HVAC field service

**Status:** Proposed pilot specification, 15 November 2026. **Market:** Serbia first. **Primary outcome:** A technician completes a multi-unit maintenance visit on a phone, the office issues a usable customer report without retyping it, and every outstanding issue has an owner and a due date.

## Customers and scope

The buyer is the owner or operations manager of a small contractor, initially a team of 2–10 people maintaining commercial premises. A solo operator uses the same organization and may schedule and perform their own visits. The initial buyer qualification is repeat work at sites with multiple installed systems. The recipient of a report is typically a site manager or another customer representative.

A **customer** owns or operates one or more **sites**. Each site contains **systems** that may have several indoor units and an outdoor unit. A **visit** is one attendance at one site. A **visit item** records what happened to one system on that attendance. A **follow-up** is a separately tracked action. A **report revision** is the customer-facing record of a particular version of the visit. These distinctions drive the UI, storage model and exports.

## Roles

| Role | Core responsibilities |
| --- | --- |
| Owner | Manages the organization, membership and all operational work. Can perform a visit. |
| Coordinator | Manages customers, sites, equipment, imports, scheduling, review, revisions and sharing. Has no membership-management authority. |
| Technician | Sees assigned visits and necessary site/system information, including service history for those systems. Records findings and submits completed fieldwork. |
| Customer recipient | Uses a scoped report link to view one issued revision and optionally acknowledge receipt. No staff account required. |

## Workspace plans and permissions

**Proposed for the pilot, 3 December 2026.** A verified account identifies a person. The plan belongs to a company. Each active membership gives that person a role in one company. Field assignment determines which visits a technician can open. A person can own company A and work as a technician in B. Selecting B must immediately apply B's permissions. A customer report link remains scoped to its frozen revision and consumes no seat.

| Section or action | Solo owner | TIM owner | TIM coordinator | TIM technician |
| --- | --- | --- | --- | --- |
| Default home | Danas, with Kancelarija available | Kancelarija | Kancelarija | Danas |
| Customers, sites, systems, equipment import, service plans | Manage | Manage | Manage | Assigned site context and permitted system history only |
| Schedule, reassign, follow-ups, office queues | Manage own work | Manage team | Manage team | Read own assignments and record follow-ups on assigned visits |
| Record readings, findings, parts, photos, download and sync | Own visits, automatically assigned | As assigned | As assigned | As assigned |
| Office review, issue/correct/share reports, receipt and billing review | Yes | Yes | Yes | No |
| Company settings and internal CSV/ZIP export | Yes | Yes | No | No |
| Invite, resend, revoke, manage members or promote a colleague | No team seats | Yes | No | No |
| Email a signed-in visit link to an existing assignee (optional dispatch feature) | No | Yes | Yes | No |
| Open directions from a field visit | Yes | Yes on assigned visits | Yes on assigned visits | Yes on assigned visits |

**Solo** gives one owner the full service cycle, including offline work, maintenance, exports and reports. From **Danas**, the owner can open an existing visit or choose **Započni posetu**, select the site and systems and start recording immediately. Create and self-assign the visit in one operation. An unscheduled start requires a connection; a previously downloaded visit uses the existing offline flow. After submission show **Pregledaj i izdaj izveštaj**. The same person can complete both steps. Issuance still requires an explicit decision and records the actor.

**TIM** includes five active staff seats in total for the pilot (owner included). A company may assign an owner/coordinator to fieldwork as well. Technicians receive only assigned visits and their necessary details. Default invitations to technician; let the owner choose coordinator. Promote an existing member to owner only through a separate, explicit owner action. Keep existing co-owners and the last-active-owner rule. The employee's signup never chooses their role. A Home/Field view selector changes navigation only.

**Pilot enrollment.** Offer **Vodim svoj servis** and **Pridružujem se timu**. The first requests a new workspace and its plan. For the closed pilot, the platform operator approves the business once, including any additional workspace requested by an existing user. Approval provisions the workspace and its first owner together. The second path opens the employer's invitation or tells the employee to ask their owner for one. Email confirmation, invitation acceptance and business approval are separate events. A person waiting for approval can still accept a valid invitation to another company. Existing active workspaces continue to operate.

**Operator access.** Start with a restricted internal directory and enrollment command. Show confirmed/unconfirmed human accounts, including accounts with zero memberships, then memberships with company, role, active status, plan and seats. Approve or decline a workspace request and record who decided. Owners manage employees. The operator authority is provisioned outside customer accounts and grants access to enrollment metadata only. Build a dedicated web dashboard when manual lookup and approvals regularly delay onboarding or a second operator needs delegated access.

## Competing workflows and pilot choices

Official product documentation reviewed 3 December 2026. The final column records our product decisions.

| Product | Observable workflow | Decision for this app |
| --- | --- | --- |
| Jobber | Field crew see their own schedule and can add job notes/photos. Admins invite a member with a preset permission level, and can see occupied seats. [Permissions](https://help.getjobber.com/en/articles/user-permissions/) · [Team invitations and seats](https://help.getjobber.com/en/articles/manage-team-members-and-seats/) | Keep three fixed staff roles for the pilot. Show seats used/reserved before inviting. Offer emailed invites alongside copy-link delivery. |
| ServiceM8 | Its single-user plan includes mobile job cards and scheduling for a sole trader. [Solo plan](https://www.servicem8.com/free-plan) | Keep the register, field visit and report in Solo. Remove the need to select oneself as a technician or send a staff link. |
| Housecall Pro | From a job's service address a field technician can open directions. A job can also carry a checklist for the assigned technician. [Directions](https://help.housecallpro.com/en/articles/2822808-directions-to-jobs-estimates) · [Field checklists](https://help.housecallpro.com/en/articles/3971521-how-do-field-techs-use-checklists-on-mobile) | Add one-tap directions using the stored address. Observe which HVAC readings are repeatedly missed before considering per-visit checklist templates. |

A separate TIM dispatch email is useful if assigned technicians miss new jobs in **Danas**. Pilot a manual send before considering automatic reminders; Jobber also documents [assignment reminders](https://help.getjobber.com/en/articles/how-to-remind-your-team-about-their-assignments/). Ask firms to demonstrate a missed dispatch and a wrong-address visit. Count successful team joins, whether the Solo owner can issue a first report unaided, and navigation failures caused by incomplete site addresses. Checklist templates remain a discovery candidate, outside the implementation queue.

## MVP requirements

| ID | Capability | Observable acceptance criterion |
| --- | --- | --- |
| P01 | Organization and access | An owner creates a workspace, invites a teammate and assigns a visit. A different organization cannot retrieve its records, files or report. |
| P02 | Equipment register | A coordinator imports a previewed CSV or XLSX list, resolves invalid rows and finds a system by site, room, label or serial. Reimport of the same mapping preserves identity. |
| P03 | Visit planning | Staff schedule one-off and recurring visits in the site's local time, choose systems and assign technicians. A repeated scheduler run creates one occurrence. |
| P04 | Multi-system service | One visit holds independent results for each planned system. A technician can add an existing site system encountered during the visit. The report distinguishes completed work, repair needs and lack of access. |
| P05 | Field evidence | A technician can record applicable work, readings with units, parts and captioned photos. A missing reading remains distinguishable from zero. Site evidence has explicit customer or internal visibility. |
| P06 | Offline fieldwork | An assigned visit downloaded online can be reopened without a connection. A saved draft and pending photos survive an application restart under normal device storage conditions. Reconnecting replays changes once. |
| P07 | Handover | Submitting a visit with unresolved planned items asks the technician to record an outcome for each. The office sees which items need a quote or a return visit and who owns the next action. |
| P08 | Customer report | An authorized issuer previews and issues a Serbian A4 PDF, shares it without a customer login, and can revoke access. An amendment creates a new immutable revision. |
| P09 | Continued service | The office can track open follow-ups, upcoming maintenance and visits ready for billing review. An owner can export core customer, site, equipment and visit data as CSV. |

## Example that anchors implementation

Seed a fictional site in Jagodina with four planned systems. Two pass the requested service. The third has a damaged air deflector and needs a quote. The fourth is behind a locked door. The visit may be submitted with those explicit outcomes. The office sees four planned, three inspected and two open actions. The recipient receives one report. Opening it does not acknowledge receipt automatically. Acknowledgement does not authorize the quoted repair. The human-readable reference is specified in [REPORTS.md](REPORTS.md).

## Commercial assumptions and success

Test Solo at RSD 1,290/month for one person and Team at RSD 2,490/month for an owner plus four additional users. Test extra Team seats at RSD 490/month and a 30-day trial. These are pricing hypotheses. Manual pilot enrollment and billing are sufficient. Enforce the seat and collaboration rules above in the pilot. The operator records any agreed extra TIM seats. Automated charging, trial expiration and tax invoicing remain separate decisions.

For an initial pilot, interview ten firms, collect anonymized examples and onboard three. Measure technician plus office time from field entry to an acceptable PDF, callbacks for missing data, second and tenth real visits per firm, paid continuation and later 90-day retention. A decision checkpoint is two of three pilot firms willing to pay to continue. No minimum threshold for time saved has been observed yet.

## Scope after the pilot

Consider QR labels, customer portfolios, inventory, accounting exports tailored to a vendor, paid SMS, enterprise service-level agreements and official regulatory forms when pilot evidence warrants them. The first release supports operational evidence and billing review. Issuing a tax invoice, approving a quote, certifying compliance and taking payment are separate business workflows.

For architecture and implementation order see [ARCHITECTURE.md](ARCHITECTURE.md), [IMPLEMENTATION_PLAN.md](IMPLEMENTATION_PLAN.md) and [DEVELOPMENT_GUIDE.md](DEVELOPMENT_GUIDE.md).
