# VAW BOS 4.0.1 — isolated staging candidate (not production deployment)

The unchanged root V4.0 frontend remains deployed from main. This folder is intentionally isolated and has a blank backend configuration. No production data or secrets are in this folder.

## Staging verification, 29 Dec 2026

- A separate Supabase Free project has the production schema, RLS, grants, and synthetic data only. No cron, real delivery worker, real recipients, or production secrets were copied.
- Tested actual database: pending/confirmed/unlinked status, duplicate and dependency checks, correction/deletion of unlinked accounts, deactivate/reactivate, ordinary member denied.
- Tested actual Auth Admin API with fictional unconfirmed signup: original stable employee ID, Auth ID, attendance, and audit preserved, old confirmation token invalidated, new email remains unconfirmed, queue empty. Confirmed account correction is deliberately blocked pending separate verified recovery.
- Tested actual meeting email queue: recipient-specific prior same-series To-Do and professional Rock recap, first-time welcome, personal Rocks excluded, subject/dedup intact, invitation/push/To-Do messages unchanged.
- V4 source with real isolated API was rendered in a Node DOM test harness for CEO/member; role-scoped Reports, Task Management, Organisation Chart, pending account status, and old demo path passed. Offline four-role smoke tests also passed. Browser binary could not be installed; full authenticated visual browser test and real email receipt are not asserted.
- Production main commit 7f81bc3629097fef3c1d6bc8cbcead29e789e685 unchanged. All 33 production tables' read-only content fingerprints matched before/after staging work; original delivery Edge Function version 13 and five-minute cron remain active, unchanged. No live migration or account change.

## Release gate

Full production backup export was blocked by the connected service. Fingerprints verify preservation but are not a recoverable data backup. Wait for the owner's verified current backup or explicit approval of the tested additive release using the rollback plan without a full export. Never deploy this staging folder to production. The private release checkpoint holds approved candidate code, SQL and rollback instructions.