# Mothball — taking Hälsoutmaningen offline (and bringing it back)

**Status: MOTHBALLED since 2026-12-12.**

The product is intentionally offline and parked. It is **not** decommissioned.
Nothing has been deleted: no infrastructure, no database, no storage object, no
Cloudflare resource, no secret, no git history. Every change below is a flag or
a schedule that can be flipped back.

If you are here to bring it back, jump to [Restore](#restore).

---

## 1. What "mothballed" means here

| Layer                                                            | State                                                      | Mechanism                                                                   |
| ---------------------------------------------------------------- | ---------------------------------------------------------- | --------------------------------------------------------------------------- |
| Public web app                                                   | **Unreachable**                                            | Worker has no public hostname (`workers_dev` + `preview_urls` both `false`) |
| Cloudflare Worker `halsoutmaningen`                              | **Exists**, with build config, env vars and secrets intact | untouched apart from the two route flags                                    |
| Supabase project `offvlyflactysibrssco`                          | **Running**, all data intact                               | untouched                                                                   |
| Database, users, training history, weights, chat                 | **Preserved**                                              | untouched                                                                   |
| Storage buckets (proof images, chat media)                       | **Preserved, still private**                               | untouched                                                                   |
| Edge Functions (`notification-dispatcher`, `invite-participant`) | **Still deployed**, dormant                                | untouched; nothing calls them                                               |
| Scheduled push/Game Master jobs (pg_cron)                        | **To be paused** — see §4                                  | `supabase/ops/mothball_pause_cron.sql`                                      |
| GitHub Actions notification cron                                 | **Stopped**                                                | `schedule:` commented out in the workflow                                   |
| Git repository                                                   | **Complete**                                               | no history rewritten, no branch deleted                                     |

---

## 2. What was changed to take it offline

### 2.1 Public hostname removed (the actual "offline" switch)

`wrangler.jsonc` gained two flags:

```jsonc
"workers_dev": false,   // drops halsoutmaningen.gbkof.workers.dev
"preview_urls": false,  // drops <version>-halsoutmaningen.gbkof.workers.dev
```

`preview_urls` matters as much as `workers_dev`: without it, any previously
issued Cloudflare **version preview URL** would keep serving a fully working
copy of the app.

These take effect through the normal release path — a push to the `production`
branch triggers Cloudflare Workers Builds, which runs `wrangler deploy` with
this config and removes the routes. The Worker, its build configuration, its
`VITE_*` production build variables and its secrets are **not** affected.

### 2.2 Scheduled notification dispatch stopped (GitHub Actions)

`.github/workflows/notification-dispatch.yml`: the `schedule:` trigger is
commented out. The workflow file, its logic and the
`NOTIFICATION_DISPATCH_CRON_SECRET` repo secret are all retained, and
`workflow_dispatch` still works for a one-off manual drain.

This was done in-repo rather than with `gh workflow disable` on purpose: it is
version-controlled, self-documenting, survives GitHub's own
"disabled for inactivity" state changes, and needs no repo-admin rights.

> GitHub had already auto-disabled this workflow for repository inactivity
> before the mothball. Commenting out the schedule makes the intent explicit
> and durable.

### 2.3 Stale local process stopped

A leftover Cloudflare-build polling loop from a September session had been
hitting the GitHub API every 20 seconds for 95 days on the dev VM. It was
killed. Nothing else on the VM was touched — in particular `gather.service`
and `evenly.service` are untouched and still running.

---

## 3. What was deliberately NOT done

- **Supabase project not paused.** Pausing is reversible, but restoring a
  paused project is a heavier operation than flipping a route flag, and the
  requirement was to preserve the database. The project stays up; the data
  layer is still protected by Supabase Auth + RLS exactly as designed. See
  §6 if you want this extra step anyway.
- **Anon key not rotated, RLS not changed, no user disabled.** All of these
  would complicate a future restore for no gain while the frontend is gone.
- **Edge Functions not deleted.** They are dormant once nothing calls them,
  and deleting them would mean redeploying (plus re-setting their secrets) on
  restore.
- **`Database Tests` / `Deploy to production` workflows left enabled.** They
  are event-triggered only (`pull_request` / `workflow_dispatch`); neither runs
  on its own, so neither is a background job. Leaving them enabled keeps the
  restore path testable.
- **No branch, tag, migration or document deleted.**

---

## 4. Outstanding step — pause the database schedulers

**This step was prepared but not applied**, because the Supabase CLI access
token on the dev VM had expired (`supabase db query` returns
`401 Invalid access token`).

Three project-specific `pg_cron` jobs are registered by the migration chain:

| Job                                     | Cadence       | Calls                                                                        |
| --------------------------------------- | ------------- | ---------------------------------------------------------------------------- |
| `halsoutmaningen-notification-dispatch` | `* * * * *`   | `_notification_dispatch_tick()` → pg_net → Edge Function → **real Web Push** |
| `halsoutmaningen-notifications-hourly`  | `*/5 * * * *` | `_notification_scheduler_tick()` (enqueues `notification_outbox` rows)       |
| `halsoutmaningen-game-master-hourly`    | `17 * * * *`  | `_game_master_tick_all()`                                                    |

The first one can send push notifications to participants' phones independently
of GitHub Actions, so it should be stopped for a genuinely quiet mothball.

> In practice the first challenge ended 2026-11-28, so these ticks most likely
> have nothing left to enqueue or send. Stopping them is belt-and-braces, not
> firefighting — but it should still be done.

To apply:

```bash
npx supabase login                     # interactive — re-auth the expired token
npx supabase link --project-ref offvlyflactysibrssco   # if not already linked
npx supabase db query --linked -f supabase/ops/mothball_pause_cron.sql
```

Expect the final `select` to return **no** `halsoutmaningen-%` rows. Any other
`cron.job` rows belong to Supabase itself and must be left alone.

The dashboard SQL editor works equally well if you prefer not to re-auth the
CLI — paste the contents of the same file.

---

## 5. Verifying it is offline

```bash
# Public app — expect a Cloudflare "not found" response, NOT 200
curl -s -o /dev/null -w '%{http_code}\n' https://halsoutmaningen.gbkof.workers.dev/

# Database schedulers — expect no halsoutmaningen-% rows
npx supabase db query --linked -f supabase/ops/mothball_pause_cron.sql

# GitHub Actions — 'Notification dispatch' must not be running on a schedule
gh run list --workflow='Notification dispatch' --limit 5
```

---

## Restore

Bringing the product back is the mirror image. Do it in this order — frontend
**last**, so the data layer and schedulers are healthy before anyone can reach
a login screen.

### Step 1 — Supabase

```bash
npx supabase login
npx supabase link --project-ref offvlyflactysibrssco
npx supabase db query --linked -f supabase/ops/mothball_resume_cron.sql
```

Confirm the verification `select` lists all three jobs with `active = true`.
If the project had also been paused in the dashboard, un-pause it first and
wait for it to report healthy.

### Step 2 — GitHub Actions

In `.github/workflows/notification-dispatch.yml`, uncomment:

```yaml
schedule:
  - cron: '*/5 * * * *'
```

> Only needed if you want the belt-and-braces GitHub dispatcher back. The
> per-minute pg_cron job restored in Step 1 is the primary sender; the Actions
> job is the fallback documented in the push design spec.

After merging, check the Actions tab — if GitHub shows the workflow as
_disabled for inactivity_, click **Enable workflow** once.

### Step 3 — Frontend

In `wrangler.jsonc`, set both flags back:

```jsonc
"workers_dev": true,
"preview_urls": true,
```

(or simply delete both lines — `true` is the default for each.)

### Step 4 — Release through the normal path

Do **not** hand-promote anything in the Cloudflare dashboard. Use the
established flow (`docs/DEPLOYMENT.md` §1.6):

```bash
# feature branch -> PR -> merge to main, then on a verified main SHA:
npm run typecheck && npm run lint && npm run test -- --run && npm run build
git push origin main:production          # fast-forward only, never --force
```

Then wait for the **production-branch** Cloudflare Workers Build (not a
`main` preview) to finish, and verify the live bundle rather than trusting the
check-run summary:

```bash
curl -s https://halsoutmaningen.gbkof.workers.dev/ | grep -oE '/assets/index-[A-Za-z0-9_-]+\.js'
# fetch that exact file and confirm the expected version string + project ref
```

### Step 5 — Smoke test

- Load the site, sign in as a real participant.
- Confirm Översikt renders the matrix (proves the Supabase read path works).
- Log a training session with a proof image (proves Storage + RLS write path).
- Confirm a push notification arrives, if push is in scope for the restore.

---

## 6. Optional: deeper lockdown while parked

Only if you want the data plane sealed too, accepting a heavier restore:

- **Pause the Supabase project** (dashboard → Settings → General → Pause).
  Data is retained; the project is unreachable until you restore it. Restoring
  can take a few minutes and must happen before Step 1 above.
- **Rotate the anon key** after the frontend is down. Remember that the key is
  baked into the Worker's build variables, so a restore then also requires
  updating `VITE_SUPABASE_ANON_KEY` in the Cloudflare build configuration.

Neither is required for the product to be offline, and neither was done.

---

## 7. Inventory worth keeping in mind on restore

- Production Cloudflare Worker: `halsoutmaningen` (account subdomain `gbkof`).
  Cloudflare's configured production branch is **`production`**, not `main`.
- Supabase project ref: `offvlyflactysibrssco`.
- Build-time variables live on the Worker's Cloudflare build configuration for
  the `production` branch — `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY`,
  `VITE_PUBLIC_SITE_URL`, `VITE_WEB_PUSH_VAPID_PUBLIC_KEY`. They are not in
  this repo and were not modified.
- Secrets never to print or commit: Supabase service-role key, VAPID private
  key, `NOTIFICATION_DISPATCH_CRON_SECRET`, any Storage signed URL.
