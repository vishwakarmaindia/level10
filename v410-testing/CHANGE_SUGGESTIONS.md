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

### W01-05 — Weekly Action Sheet requirements
- One consolidated sheet covering all Rocks and their weekly actions for the selected employee and quarter, rather than separate Focus Sheets or one sheet per Rock.
- Header: name, department, financial year/quarter, and available employee details (e.g., designation). Do not invent missing details.
- For every Rock: title, completion timeline/duration in weeks, and week-numbered actions. Show existing planned start and target completion dates when available.
- Leave missing actions or unfilled details visibly blank with adequate writing space for completing the printed sheet by hand.
- Print/download PDF; aim for a single readable landscape sheet, with clear pagination only if the quantity of Rocks/actions makes one page unreadable.
- Allow members to print their own or other Rocks they are authorised to view; respect departmental and menu permissions.
- This replaces W01-02. No separate Weekly Focus Sheet is to be added.

### Design considerations for review (not independently approved)
- Employee workspace can include reporting manager, Weekly Action Sheet and applicable performance/attendance history. Apply server-side authorization, not just menu visibility.
- Meeting editing may include series, departments, facilitator, agenda, duration and per-meeting reminders as permitted; concluded meetings remain historical unless reopened by an authorized person.

## Future weeks

Append each week with its date range, received dates and unique IDs. Keep all statuses pending unless Vinod explicitly approves them. Record approval date, testing outcomes, release version and release date when applicable.

No implementation or production change has been authorized by this register.
