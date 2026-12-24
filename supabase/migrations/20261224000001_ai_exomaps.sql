-- CONECTR for AI: ExoMaps joins XPENC and PLANR.
--
-- ExoMaps shares saved places and location alarms (format `exomaps-ai`,
-- never live location) and takes suggestions (add_place, add_alarm,
-- set_alarm_enabled, remove_alarm) that the user accepts in ExoMaps.
-- Paste into the SQL Editor and run once, after 20261223000001_ai_mcp.sql.

alter table public.ai_snapshots drop constraint ai_snapshots_app;
alter table public.ai_snapshots add constraint ai_snapshots_app
  check (app in ('xpenc', 'planr', 'exomaps'));

alter table public.ai_requests drop constraint ai_requests_app;
alter table public.ai_requests add constraint ai_requests_app
  check (app in ('xpenc', 'planr', 'exomaps'));
