-- ============================================================================
-- MOTHBALL — pause every project-specific pg_cron job (2026-12-12)
--
-- Operational script, NOT a migration: this toggles RUNTIME SCHEDULES only.
-- No schema, no data, no function definition is touched. A fresh database
-- built from supabase/migrations/ must still come up fully working, which is
-- exactly why this does not live in the migration chain.
--
-- Run:   npx supabase db query --linked -f supabase/ops/mothball_pause_cron.sql
--   (or paste into the Supabase dashboard SQL editor)
--
-- Reverse with: supabase/ops/mothball_resume_cron.sql
-- Full context: docs/MOTHBALL.md
--
-- The three jobs, as registered by the migration chain:
--   halsoutmaningen-game-master-hourly    '17 * * * *'  _game_master_tick_all()
--   halsoutmaningen-notifications-hourly  '*/5 * * * *' _notification_scheduler_tick()
--   halsoutmaningen-notification-dispatch '* * * * *'   _notification_dispatch_tick()
--
-- The last one is the important one: it drives pg_net -> the
-- notification-dispatcher Edge Function -> real Web Push to real phones.
-- Leaving it running would push notifications for an offline product.
--
-- Idempotent: unscheduling an absent job is reported and skipped, not fatal.
-- ============================================================================

do $$
declare
  j text;
begin
  foreach j in array array[
    'halsoutmaningen-notification-dispatch',
    'halsoutmaningen-notifications-hourly',
    'halsoutmaningen-game-master-hourly'
  ] loop
    begin
      perform cron.unschedule(j);
      raise notice 'mothball: unscheduled %', j;
    exception when others then
      raise notice 'mothball: % NOT unscheduled (%) — already absent, or pg_cron unavailable', j, sqlerrm;
    end;
  end loop;
end $$;

-- Verification: expect ZERO rows whose jobname starts with 'halsoutmaningen-'.
-- Any other rows belong to Supabase itself and must be left alone.
select jobname, schedule, active
from cron.job
order by jobname;
