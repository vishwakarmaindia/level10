# VAW BOS — Week-wise Change Suggestion Register

Current live version: V4.1.0  
Proposed next version: V4.2.0 (version number subject to Vinod Gajjar's approval).  
Register created: 02 January 2027 (IST).

## Release rule

Collect and date suggestions week by week. Preserve this register and append new entries rather than replacing earlier ones. Consolidate requirements for the next version, review them with Vinod Gajjar, and obtain his explicit approval **before implementation or deployment**. No live application, existing data, permissions or notifications may be changed as part of recording suggestions. After approval, use an isolated testing environment, perform regression and permission tests, verify a recovery checkpoint, and preserve existing data and notification settings before any production upgrade.

Status values: Pending approval; Approved; In development; Tested; Released; Deferred; Superseded. Approval date and release version remain blank until expressly confirmed.

## Week 1 — 01–07 January 2027

Received: 02 January 2027 (IST). Active entries below are **Pending approval**. Superseded entries are retained for audit only.

| ID | Date received | Module | Change suggestion | Status | Approval date | Released in |
|---|---|---|---|---|---|---|
| W01-01 | 02 Jan 2027 | Organisation Chart | Click an employee to open a workspace where authorised users can add/edit that person's Daily Default Diary, Rocks, scorecards, tasks, profile and other applicable records. Respect menu permissions and departmental scope. | Pending approval | — | — |
| W01-02 | 02 Jan 2027 | Quarterly Rocks | ~~Create a Weekly Focus Sheet directly from quarterly Rock actions.~~ Withdrawn by the user; superseded by W01-05 (Weekly Action Sheet). Do not implement a separate Focus Sheet. | Superseded | — | — |
| W01-03 | 02 Jan 2027 | Meeting Scheduling | Allow authorised users to edit scheduled meetings before they start, including date/time, title/subject, participants and other meeting details. Preserve existing invitation/notification behavior when rescheduling. | Pending approval | — | — |
| W01-04 | 02 Jan 2027 | Meeting Calendar | Show the meeting series/team name in red above or below the title, highlight cards on cursor hover, and open editing on click for authorized upcoming meetings. Always show concluded meetings compactly; group multiple concluded meetings in an expandable dropdown with View History, Reopen, Attendance and Preparation Sheet actions. | Pending approval | — | — |
| W01-05 | 02 Jan 2027 | Quarterly Rocks | Replace the proposed Weekly Focus Sheet with one consolidated **Weekly Action Sheet** for the selected employee and quarter. Show all their quarterly Rocks, associated weekly actions, and each Rock's completion timeline (number of weeks to complete). Header: employee name, department, quarter and relevant user details. Provide a PDF/print option for any authorised viewer of those Rocks. Use blank writable spaces for missing action details so the printed sheet can be completed manually. Do not create a separate Focus Sheet. | Pending approval | — | — |
| W01-06 | 02 Jan 2027 | Reports / Attendance | In the Combined Attendance Report, first display the last eligible meeting's attendance report and then a quarter-wise cumulative attendance report. Add multi-select filters for meetings and employees/users, plus department where applicable, with All/Select All and clear filters. Show invited/expected, present, absent and not-marked separately and calculate presence ratio for the selected invited attendance opportunities. Use the April–March financial-year quarters and actual eligible meetings only. | Pending approval | — | — |
| W01-07 | 02 Jan 2027 | Meeting Scheduling / Attendance | Verify whether upcoming meetings already have an editable attendance-opening window; if missing or incomplete, add an authorised CEO/Admin/facilitator setting when scheduling or editing applicable upcoming meetings. Configure the attendance opening by date/time or relative hours before the meeting; configure closing time or open duration in hours/minutes, with the existing conclusion cutoff and default behavior preserved unless changed. Show the effective attendance window to invited members and enforce it server-side. | Pending approval | — | — |

| W01-08 | 02 Jan 2027 | Scorecard / KPIs | Allow users with Scorecard access to create their own KPIs, and authorised facilitators to create KPIs for members within their permitted departments. Manage KPI definitions and targets quarter-wise; allow selected KPIs to be carried forward to the next quarter or a selected quarter in the next financial year. Preserve historical targets and weekly results; copy selected definitions rather than overwriting past records. | Pending approval | — | — |

### W01-05 — Weekly Action Sheet requirements
- One consolidated sheet covering all Rocks and their weekly actions for the selected employee and quarter, rather than separate Focus Sheets or one sheet per Rock.
- Header: name, department, financial year/quarter, and available employee details (e.g., designation). Do not invent missing details.
- For every Rock: title, completion timeline/duration in weeks, and week-numbered actions. Show existing planned start and target completion dates when available.
- Leave missing actions or unfilled details visibly blank with adequate writing space for completing the printed sheet by hand.
- Print/download PDF; aim for a single readable landscape sheet, with clear pagination only if the quantity of Rocks/actions makes one page unreadable.
- Allow members to print their own or other Rocks they are authorised to view; respect departmental and menu permissions.
- This replaces W01-02. No separate Weekly Focus Sheet is to be added.

### W01-06 — Combined Attendance Report layout
- Section 1: Last Meeting Attendance — meeting title, team/series, date, expected/invited members, present, absent, not marked and presence percentage; compact member-level status.
- Section 2: Quarter-wise Attendance — financial-year/quarter selector; multi-select meetings and employees, department filter; compact employee summary with meeting-wise status and totals/percentages. Uninvited meetings are not counted against employees. Make the denominator clear and do not silently equate unmarked attendance to confirmed absence.
- Include a compact view and print/export where applicable; filters respect existing role/department permissions.

### W01-07 — Meeting-specific attendance timeframe
- On Schedule/Edit upcoming meeting: Attendance Settings, with selectable opening lead time (hours/minutes before the start) or explicit IST date/time; configurable closing time or duration of the attendance window.
- Retain existing attendance defaults for meetings without overrides. Validate start/end and keep normal self-check-in closed after conclusion; preserve existing attendance records, timestamps and audit trail. Recompute relative windows if a meeting is rescheduled; show the effective local times to avoid confusion.
- Example for review: attendance opens 1 hour before a 10 AM meeting (9 AM IST) and a 2-hour duration closes at 11 AM IST or conclusion, whichever is earlier. Example only, not a new default.
- Only authorised meeting managers can edit the window; invited members can mark their own attendance only within the applicable window.

### W01-08 — Quarterly Scorecard KPI ownership and carry-forward
- Employee with Scorecard/Core Team access: add a new KPI assigned to themselves, with KPI name, unit, target, target rule and the financial year/quarter. Retain their ability to enter weekly achievements and notes.
- CEO/Admin: manage all employee KPIs. Facilitator: create member KPIs only where the assigned Scorecard/Core Team menu permission and department scope allow. Enforce the same permissions server-side.
- Scorecards apply to the selected financial-year quarter (April–March FY); weekly achievement entry continues within that quarter. Show historical quarters separately and preserve past KPI definitions, targets, ownership and actual achievements.
- Provide tick-box selection of one or multiple KPI definitions and an explicit destination quarter, including next quarter or the desired quarter in the next financial year. Copy selected KPI definitions/targets into the destination, without copying past achievement values or overwriting existing records; validate duplicates and keep a reference to the source. Allow review of destination targets before saving.
- Suggested controls for review: financial year and quarter selectors, Add My KPI, Add Member KPI (authorised facilitator/CEO), and Carry Forward Selected KPIs. No automatic carry-forward or retroactive edits unless expressly approved.
- **Status:** Recorded only on 02 January 2027. Awaiting explicit approval to implement; V4.2.0 testing/upgrade process remains paused.

### Design considerations for review (not independently approved)
- Employee workspace can include reporting manager, Weekly Action Sheet and applicable performance/attendance history. Apply server-side authorization, not just menu visibility.
- Meeting editing may include series, departments, facilitator, agenda, duration and per-meeting reminders as permitted; concluded meetings remain historical unless reopened by an authorized person.

## 02 January 2027 — V4.2.0 testing resumed

Vinod approved resuming the new-version work. The seven active Week 1 suggestions (W01-01 and W01-03 through W01-08) are included in the isolated offline review build. W01-02 remains superseded. Browser testing verified the new employee workspace diary entry, Weekly Action Sheet preview, meeting edit and attendance-window settings, combined attendance filtering, member KPI creation and quarterly carry-forward. Automated mock tests also verified departmental facilitator restrictions, historical score preservation and duplicate rejection.

**Release status:** Offline UI/functional review only. Real Supabase integration, server-side authorization, database migration/rehearsal, notification regressions and backup/recovery verification remain release gates. Production remains on V4.1.0; no live migration or production deployment has been performed. The V4.2.0 testing branch contains the offline review build in `v420-testing/index.html`. Do not deploy this offline file as the company app.

## 02 January 2027 — W01-08 additional approved scorecard changes

- Historical KPIs are grouped by past financial-year quarter, at the bottom of Quarterly Scorecards in collapsed dropdowns. Historical score targets and achievements are read only.
- Multiple past KPIs can be selected across quarters and copied into an editable destination quarter with individual revised targets. Duplicate lineage/name copies are blocked; all past results remain unchanged.
- Weekly entry is limited to the nearest scheduled future eligible meeting per member, requiring their invitation and scope. No later-meeting or historical score entries can be saved in the offline adapter.
- CEO/Admin may delete active current/future KPIs. Deletion archives the KPI, removes empty future rows, preserves entered results and audit history. Facilitators and members cannot delete KPIs.
- Status: approved by the user and implemented in the offline V4.2.0 testing branch. Automated offline regression and permission checks passed. Live database integration, server-side enforcement and notification testing remain pending; production is unchanged.

## 02 January 2027 — Additional approved facilitator action rights and release gate

Vinod approved final testing and V4.2.0 deployment only without affecting production records and notifications. Added a granular CEO/Admin-controlled checklist within the already assigned facilitator modules and departments. Ten available V4.2 action rights cover profile, diary, Rocks, KPI definitions, carry-forward, KPI entry, tasks, to-dos, scheduled meeting editing and attendance-window settings. KPI deletion and granting rights remain CEO/Admin only. Existing module-level rights are preserved when no explicit granular selection exists; explicit empty selection withdraws the new delegated actions. Own work permissions remain intact.

- Updated offline practice UI and regression tests: passed selective rights, module and department restrictions, no self-escalation, revocation, preservation of own work and earlier V4.2 features.
- Separate staging database only: created private granular-rights tables, audit and authenticated invoker RPC wrappers with server-side CEO, module and department checks. Ran rollback-only tests as synthetic CEO/facilitator: grant, deny, cross-department, self-escalation, invalid menu, privacy, revocation, no direct-table grant all passed. These test the rights-management API and permission predicate, not full domain API enforcement.
- Security advisors checked; private rights tables are intentionally deny-by-default (RLS enabled, no direct authenticated grants).
- Connected staging rights-review build is a partial integration. Other V4.2 new domain workflows remain practice-only; cannot promote until database-backed domain APIs and all legacy write paths enforce the rights, migration/rollback rehearsal and full notification regression pass.
- Production checked read-only: V4.1.0 main blob unchanged, no vaw420 schema, scheduler active. No production data, grants, reminder settings, jobs, edge functions or app deployment changed. Existing live data may change through normal employee usage. No production release performed.

## Future weeks

Append each week with its date range, received dates and unique IDs. Keep all statuses pending unless Vinod explicitly approves them. Record approval date, testing outcomes, release version and release date when applicable.

Release requires completion of the above gates and Vinod's explicit production deployment approval. The register itself does not authorize live changes.
