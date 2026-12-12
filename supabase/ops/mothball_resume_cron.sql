-- ============================================================================
-- RESTORE — re-register every project-specific pg_cron job
--
-- The exact inverse of supabase/ops/mothball_pause_cron.sql. Schedules and
-- commands below are copied verbatim from the migrations that originally
-- registered them, so this reproduces the pre-mothball runtime state:
--
--   halsoutmaningen-game-master-hourly    20260904130100_game_master_engine.sql
--   halsoutmaningen-notifications-hourly  20260912100000_notifications_correction.sql
--                                         (cadence corrected from the original
--                                          '30 * * * *' in 20260911090300)
--   halsoutmaningen-notification-dispatch 20260913060000_notification_dispatch_pg_net.sql
--
-- Run:   npx supabase db query --linked -f supabase/ops/mothball_resume_cron.sql
--   (or paste into the Supabase dashboard SQL editor)
--
-- cron.schedule() on an existing job name UPDATES it rather than erroring, so
-- this is safe to run more than once.
--
-- ONLY run this as part of a real restore — see docs/MOTHBALL.md §Restore.
-- Bringing these back while the frontend is still offline means users get
-- push notifications pointing at a dead URL.
-- ============================================================================

do $$
begin
  perform cron.schedule(
    'halsoutmaningen-game-master-hourly',
    '17 * * * *',
    'select public._game_master_tick_all();'
  );
  perform cron.schedule(
    'halsoutmaningen-notifications-hourly',
    '*/5 * * * *',
    'select public._notification_scheduler_tick();'
  );
  perform cron.schedule(
    'halsoutmaningen-notification-dispatch',
    '* * * * *',
    'select public._notification_dispatch_tick();'
  );
  raise notice 'restore: all three halsoutmaningen pg_cron jobs re-registered';
exception when others then
  raise notice 'restore: pg_cron unavailable (%) — jobs NOT registered', sqlerrm;
end $$;

-- Verification: expect all three 'halsoutmaningen-%' jobs, active = true.
select jobname, schedule, active
from cron.job
where jobname like 'halsoutmaningen-%'
order by jobname;
