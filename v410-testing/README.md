# VAW BOS V4.1.0 — TESTING REVISION 2 ONLY, DO NOT MERGE OR INSTALL ON PRODUCTION
This branch is based on V4.0.1. Its index connects only to the existing isolated VAW staging Supabase project. The original main branch and live site remain V4.0.1. Staging contains synthetic accounts and data; never enter actual employee data or credentials here. No delivery cron or delivery worker is enabled in staging; account email and device registration are disabled in the testing frontend.

## Review
* Quarterly Rocks: April–March financial year; quarter selection, weekly action plan, end-quarter Done/Not Done outcome, CEO closure, locked historical results, linked carry-forward and CSV. Example previous-quarter incomplete Rock remains Not Done + Carried Forward.
* Daily Default Diary: nested under Task Management; independent dated occurrences; inclusive start/end dates (blank end = ongoing); 10 AM default IST; daily, every 2 days, weekly, fortnightly, monthly, quarterly, six-monthly, yearly, Mon–Sat working days, custom interval. Month-end clamping; completion timestamps, late/missed status, optional completion remarks; one-click checkbox in first column, persisted DONE, stop or change future end date, CSV report. Interactive performance dashboard with status, due/completion ratio, date trend, department and employee drill-down. Table headings across application sort ascending/descending and open a text/exact-value filter; the existing report section shows its loaded rows in a scrollable table. Resume by creating a new schedule. Holidays, approved leave, photo/document evidence, and real reminder dispatch are not implemented in this testing build.
* Member / facilitator: independent access and facilitator flags for Tasks, Diary, Level 10, Core Team and Organisation Chart. Scope selected departments or all. Unconfigured existing profiles keep legacy behavior. Scoped facilitators do NOT receive legacy global coordinator privileges. The scoped Level 10 page supports authorized scheduling and live attendance with audit; the full original agenda/conclusion/notification workflow and legacy RPC/menu authorization coverage require additional testing and implementation before promotion. Scoped Organisation Chart is a compact reporting-relationship directory. The existing full chart remains available for ordinary/unrestricted profiles.
* Use the separate offline HTML for interactive CEO/member practice. Sample data is fictional and in-memory. Switch roles to test the selected access. The staging connected build is for synthetic accounts only.

## Verification performed
- Real staging API: inclusive diary end date, every-two-days recurrence and 10:00 IST, assigned employee completion, optional remarks (including previously mandatory-remark fixtures), idempotent completion, cross-department writes and self-escalation blocked, scoped scheduling and listing.
- Real staging API: ended quarter Not Done, CEO closure, carry-forward linked record, original incomplete status retained, historical edit and duplicate carry blocked.
- Node simulated DOM rendering using offline data and real staging API sessions for CEO and restricted facilitator. Actual visual browser testing remains outstanding.
- Actual external emails and push notifications not sent. No production writes, production still has no vaw410 schema; existing index blob, five-minute scheduler and delivery Edge Function v13 unchanged.
- migration.sql is the consolidated candidate, incorporating scope NULL-check fix and attendance audit fix. It is for review only; do not run again against the existing staging project (objects are already installed), and never run against production until review, backup and release approval.

## Revision 2
- One Quarterly Rocks sidebar entry; historical outcomes and carry-forward remain integrated on the same page.
- One-click diary completion with optional inline remark; authorized owner-only writes, backend idempotence and timestamp retained.
- Column sort/filter is applied to loaded rows in the rendered tables, not to unrequested server-side data.
- Dashboard chart interactions and typed sorting/filtering tested with the Node simulated DOM; full visual browser validation is still outstanding.

## Final release rehearsal — 31 December 2026
**Production promotion remains on hold.** The live index and delivery configuration were checked read-only and remain the V4.0.1 baseline. No production migration or notification changes were made.

- Re-ran R2 diary/table/report simulated UI tests and staging authentication/permission integration. Blank completion remarks and idempotence passed.
- Direct test with synthetic scoped facilitator exposed two out-of-scope employees through the legacy directory. Staging guard was applied and verified: old and new directories now agree, CEO retains full company access, and out-of-scope legacy profile lookup and disabled task assignment are denied.
- Added restrictive Task Management data policy and direct task history guard; the consolidated migration contains the new guard definitions. Real staging API: CEO can create and retrieve a synthetic legacy task; the disabled Tasks member cannot create or retrieve its history. Existing unconfigured employee behavior is preserved by design but broader legacy menu/RPC access regression testing still required.
- Blocking release checks: full Level 10 conduct/conclusion workflow for delegated department facilitators, additional legacy authorization review, actual browser rendering, verified current database backup/restoration, and real delivery compatibility (without sending notifications to employees during tests). Staging has no cron schema or delivery worker. Do not merge or install until each blocker passes.
