# Project state

## Quote follow-up and linked repair visits

- Office owners and coordinators record **Ponuda poslata**, then **Klijent prihvatio** with an internal note documenting the agreement for a site visit.
- Accepted open quotes expose **Zakaži povratnu posetu** in **Sledeće radnje**. The scheduler creates a repair visit for the original site and system. The action retains its deadline and stays open until explicitly completed.
- Migrations **056–057** are applied to the local development database. Migration 056 extends the existing follow-up RPC and queue. Authorization, action versions, private audit events and one booking per action are enforced in PostgreSQL. Acceptance notes are exposed only through the office read.
- Existing quotes start with no recorded dispatch or acceptance. Historical completed quotes remain closed. Customer report receipts and quote acceptance are separate workflows.
- Follow the contracts in [BACKEND.md](BACKEND.md#m3g-follow-up-commands) and [FRONTEND.md](FRONTEND.md#m3g-office-actions). Apply versioned migrations before running the updated UI. Staging remains deferred.
