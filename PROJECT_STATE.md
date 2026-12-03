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
