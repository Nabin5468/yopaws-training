# YoPaws Training: setup, hosting and handover

A mobile-first training-management app for assistance-dog teams. **Clients** log training sessions (with photos, a voice memo and a short video), follow a five-stage program and read coach feedback. **Coaches** see their assigned teams, an attention list and a review queue. **Administrators** manage users, coach assignments, stages and storage quotas.

It is a static web app (`index.html` + `config.js`) that talks directly to a **Supabase** project. All security is enforced inside the database (Row Level Security), not just hidden in the screens. There is no demo mode and no sample data: the app is empty until real people sign up.

> **Status:** the database rules and the app were tested end to end (see `TEST_RESULTS.md`), but against a local Postgres, not against a live Supabase project. Follow the "Final check" below on your real project before going live.

## What you need
- A free Supabase account (https://supabase.com) for the database, sign-in and file storage.
- Any static host for the two files (Netlify, Cloudflare Pages, Vercel, GitHub Pages, or your own web server). It must be served over **https**.
- About 30 minutes.

Per the project brief, the Supabase project, the hosting account and the domain should be created under **YoPaws' own accounts**, not a student's.

## 1. Create the Supabase project
1. In Supabase, click **New project**. Choose a name, a strong database password (store it somewhere safe) and the region closest to your users (for Canberra, Sydney).
2. Wait until the project finishes setting up.

## 2. Create the database
1. Open **SQL Editor > New query**.
2. Paste the whole of `supabase/schema.sql` and click **Run**. It should finish with "Success". Run it **once**, on a new project.
3. This creates the tables, the Row Level Security rules, the evidence limits and the private `evidence` storage bucket.

## 3. Connect the app
1. In Supabase open **Project Settings > API**.
2. Copy the **Project URL** and the **anon public key** into `config.js`. (The anon key is meant to be public. Never put the `service_role` key in this app.)

## 4. Sign-in settings
In **Authentication**:
- **URL Configuration:** set **Site URL** to the address where the app will be hosted (for example `https://training.yopaws.com.au`). Add the same address under **Redirect URLs**. Email links (confirmation, password reset) use this.
- **Providers > Email:** leave enabled. "Confirm email" is on by default, which is recommended: new users click a link in their email before signing in.
- **Email sending:** Supabase's built-in email is limited to a few messages per hour. Before launch, set up your own SMTP service under **Authentication > SMTP Settings**.
- **Optional Google / Microsoft (azure) / Apple sign-in:** enable the provider in **Authentication > Providers** (each needs an app registered under YoPaws' own account), then list it in `config.js`, for example `PROVIDERS: ["google"]`. Leave the list empty to show email sign-in only.

## 5. Host the app
Upload the two files `index.html` and `config.js` to your static host (with Netlify, drag the folder into the deploy box). Open the address and you should see the sign-in screen. If you see "Setup needed", `config.js` is not filled in correctly.

## 6. Create the first administrator
1. Open the app and **Create account** with Yevette's (or the owner's) email. Confirm the email, sign in and accept the consent screen.
2. In Supabase **SQL Editor**, run (with the real email):
   ```sql
   update public.profiles set role = 'admin' where email = 'owner@example.com';
   ```
3. Sign out and back in. You now have **Users** and **Teams** in the menu.

From then on the administrator does everything in the app: **Users** promotes people to `coach` (or `admin`), and **Teams** assigns a coach to each dog, sets the training stage and the storage quota.

## 7. Final check on your live project (15 minutes)
1. Create two client accounts in two different browsers (or private windows). Each adds a dog.
2. In each, add a training log with a photo. Confirm client A **cannot** see client B's dog or logs.
3. As admin, make a third account a coach and assign it to client A's dog. Confirm the coach sees only client A, can send feedback, and client A sees that feedback.
4. Add a log with a short video and a voice memo. Confirm they play back.
5. In client A's **Settings**, download the data export, then delete the training data and confirm the logs and files are gone.

## Daily operation
- **New client:** they sign up themselves and add their dog. The administrator assigns a coach in **Teams**.
- **Reset a forgotten password:** the user clicks **Forgot password** on the sign-in screen.
- **Remove a person completely:** Supabase **Authentication > Users > delete**. This removes their profile, dogs, logs and database records. Ask them to use **Delete my training data** in Settings first, or delete their files in **Storage > evidence**, so no files are left behind.
- **Backups:** Supabase takes daily backups on paid plans; on the free plan, export regularly (Database > Backups, or `pg_dump`). Decide on a retention policy with YoPaws and confirm current plan limits on supabase.com/pricing.
- **Storage:** each team has a quota (default 200 MB, set per team in **Teams**). Watch the project's overall storage in Supabase.

## User guides
**Client**
1. Create an account, accept the consent, add your dog.
2. **Home** shows your dog, current stage, next task, recent logs and feedback.
3. **Program:** tick milestones as your dog achieves them. When every goal in a stage is complete, you move to the next stage.
4. **New log:** fill in date, minutes, environment and notes. Optionally add up to 3 photos, one voice memo (5 min max) and one video (2 min / 100 MB max). Save is available once the required fields are filled.
5. **History** and **Progress** show your logs, completion and weekly activity. **My dog** edits details and the photo.

**Coach**
- **Overview:** each assigned team with a "Needs attention" list (no log for 7+ days, logs awaiting feedback, stalled goals).
- **Open team:** progress and all logs (with photos, voice and video). Write feedback under any log, or set the team's stage.
- **Review queue:** every log without feedback, oldest first.

**Administrator**
- **Users:** change a person's role (you cannot change your own).
- **Teams:** assign a coach, set the stage, set the storage quota.

## Known limits and next steps
- No email or push reminders, and no AI transcription yet (listed as future scope in the project brief).
- A log cannot be edited after saving; the owner can delete all their training data from Settings.
- Voice and video lengths are measured in the browser and recorded with the file; the database enforces the maximums but cannot independently measure the media.
- One list of clients per coach is read in pages of 1,000 rows up to a cap (6,000 logs in view). Very large organisations would need paging in the screens.
- Native iOS/Android store apps are not included. The app works in any modern phone browser and can be added to the home screen.
- Third-party hosts (the Supabase JavaScript library and Google Fonts) are loaded from public CDNs. For a stricter setup, download and host them yourself.

## Project files
- `index.html`: the app (one file: screens, logic, styles).
- `config.js`: the only file you edit for a new environment.
- `supabase/schema.sql`: database, security rules, storage rules.
- `supabase/tests/`: the permission test suite (`rls_test.py` + `test_stubs.sql`). Run it against any scratch Postgres (not your live project): create a database, run `test_stubs.sql`, then `schema.sql`, then `python3 rls_test.py` with `PGHOST`/`PGPORT`/`PGUSER`/`PGDATABASE` set. It checks that clients cannot reach each other's data and that limits are enforced.
- `TEST_RESULTS.md`: what was tested and the results.
