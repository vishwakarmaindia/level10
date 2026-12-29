# VAW BOS 4.0.1 — staged frontend, not deployable

This folder is deliberately isolated from the repository root. Do not merge or deploy it as the production site. The live root index, help, service worker, manifest, configuration, database and notification system are unchanged.

The approved Beta 3 frontend has been matched against the exact V4.0 production baseline. The candidate removes production connection values and is intended only for a separate staging origin and staging database using synthetic records.

Before deployment:
- Verify current Supabase schema, RLS, auth and account-management RPCs, including activated-account recovery and safe dependency checks.
- Establish a verified backup and restoration route.
- Test report access, historical attendance and delivery completeness; test mobile/desktop navigation.
- Verify reminder enrichment on synthetic recipients; preserve existing queue, deduplication, schedule, email/push delivery and worker. No SQL is applied by this branch.
- Validate account management and email changes, then test the final merged frontend, including existing login/demo behavior.
- After successful staging, prepare a minimal production change against the current main commit, preserving existing configuration. Verify rollback and release.

The separate approved offline beta passed its scripted navigation and report checks; this does not constitute production integration testing. No live rollout is authorized from this staging folder alone.
