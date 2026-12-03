# Test results

Run on 25 November 2026 against a local PostgreSQL 16 with Supabase-style stand-ins for the auth and storage schemas. **Not run against a live Supabase project**: repeat the "Final check" in README.md there.

## 1. Database security suite: 58 of 58 passed (`supabase/tests/rls_test.py`)
Covers, with four real user identities (two clients, a coach, another coach, an administrator) plus anonymous access:
- A client sees only their own dog, goals, milestones, logs, media and files; another client's rows are invisible and cannot be modified or deleted.
- A client cannot promote themselves, assign themselves a coach, raise their quota or forge the author of a log.
- Coaches see only assigned teams, can give feedback only on assigned teams, cannot create or delete logs and cannot read other coaches' teams.
- Evidence limits enforced by the database: 3 photos, 1 voice memo (max 5 min), 1 video (max 2 min and 100 MB), per-team storage quota, file path must start with the dog's id.
- Private storage: uploads only into your own dog's folder; reads limited to the team; others blocked.
- Administrator can change roles, assign coaches and set quotas; a client cannot be assigned as coach.
- Deleting your own logs cascades to media records. Anonymous users are blocked on every table.

One real bug was found and fixed during this testing (a new client could not add their first dog because of how the dog visibility rule was written).

## 2. Application end-to-end: 33 of 33 passed
The real app code was run in a headless browser against the real database and its security rules (through a test shim standing in for the Supabase JavaScript library):
- Unconfigured app shows "Setup needed" and no demo accounts anywhere.
- Sign up, wrong-password error, consent, add dog, program of 5 stages / 30 milestones, stage advances automatically, log with a compressed photo, 3-photo limit, dog details and photo, progress page.
- A second client sees none of the first client's data.
- Admin sees all teams, lists users, cannot change own role, promotes a coach, assigns the coach, sets a quota.
- Coach sees only the assigned team, no admin menu, review queue, sends feedback; the client then sees it with the coach's name.
- Data export downloads a file; "Delete my training data" removes logs, media rows and stored files; short password rejected; mobile layout.

## Not covered
- A live Supabase project, real emails, social sign-in providers, and real video/voice recording on real phones (record and upload on iOS and Android browsers once, as part of acceptance).
- Load and penetration testing.
