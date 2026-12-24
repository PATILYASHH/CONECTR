-- ExoCloud for ExoMaps: ExoMaps keeps your saved places, saved routes,
-- location alarms, trips and map settings in ExoCloud too, encrypted on the
-- phone with the account's ExoCloud key (the same key CONECTR uses), next
-- to XPENC's and PLANR's backups, with its own latest and retention.
--
-- Paste into Supabase dashboard → SQL Editor → Run, once, after the
-- earlier migrations. Until it's run, ExoMaps says ExoCloud isn't ready
-- yet and keeps everything on the phone; nothing else changes.

-- ---------------------------------------------------------------------------
-- 'exomaps' as a third app.

alter table public.exocloud_backups
  drop constraint exocloud_backups_app;
alter table public.exocloud_backups
  add constraint exocloud_backups_app
    check (app in ('xpenc', 'planr', 'exomaps'));

-- ---------------------------------------------------------------------------
-- Storage room for three apps: 10 committed each, plus uploads in flight.

drop policy "ExoCloud: upload to own folder" on storage.objects;

create policy "ExoCloud: upload to own folder"
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'exocloud'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and public.exocloud_object_count((select auth.uid())) < 60
  );

-- ---------------------------------------------------------------------------
-- exocloud_commit_app, now taking 'exomaps' too. Otherwise unchanged.

create or replace function public.exocloud_commit_app(
  p_app text,
  p_object_path text,
  p_replacing uuid,
  p_size_bytes integer,
  p_device_id text,
  p_device_name text,
  p_backup_modified_at timestamptz,
  p_source_file text,
  p_content_sha text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_latest uuid;
  v_row public.exocloud_backups;
  v_removed text[];
begin
  if v_user is null then
    raise exception 'not_signed_in';
  end if;
  if p_app not in ('xpenc', 'planr', 'exomaps') then
    raise exception 'exocloud_bad_app';
  end if;
  if split_part(p_object_path, '/', 1) <> v_user::text then
    raise exception 'exocloud_bad_path';
  end if;
  if not exists (
    select 1 from storage.objects
    where bucket_id = 'exocloud' and name = p_object_path
  ) then
    raise exception 'exocloud_missing_object';
  end if;

  -- One commit per account and app at a time.
  perform pg_advisory_xact_lock(
    hashtextextended('exocloud:' || v_user::text || ':' || p_app, 0)
  );

  select id into v_latest from public.exocloud_backups
  where user_id = v_user and app = p_app
  order by created_at desc
  limit 1;
  if v_latest is distinct from p_replacing then
    raise exception 'exocloud_conflict';
  end if;

  insert into public.exocloud_backups (
    user_id, app, object_path, size_bytes, device_id, device_name,
    backup_modified_at, source_file, content_sha
  ) values (
    v_user, p_app, p_object_path, p_size_bytes, p_device_id, p_device_name,
    p_backup_modified_at, p_source_file, p_content_sha
  )
  returning * into v_row;

  with old as (
    select id from public.exocloud_backups
    where user_id = v_user and app = p_app
    order by created_at desc
    offset 10
  ),
  gone as (
    delete from public.exocloud_backups b
    using old
    where b.id = old.id
    returning b.object_path
  )
  select coalesce(array_agg(object_path), '{}') into v_removed from gone;

  return jsonb_build_object(
    'backup', to_jsonb(v_row),
    'removed', to_jsonb(v_removed)
  );
end;
$$;

-- (Grants on exocloud_commit_app are kept by create or replace.)

-- ---------------------------------------------------------------------------
-- exocloud_forget_app: "Delete my cloud data" in an app. Removes every
-- backup row of p_app for the signed-in account and returns their object
-- paths, for the phone to delete from the bucket (the bucket's delete
-- policy already lets owners delete their own folder). Other apps' backups
-- are untouched.

create function public.exocloud_forget_app(p_app text)
returns text[]
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_paths text[];
begin
  if v_user is null then
    raise exception 'not_signed_in';
  end if;
  if p_app not in ('xpenc', 'planr', 'exomaps') then
    raise exception 'exocloud_bad_app';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended('exocloud:' || v_user::text || ':' || p_app, 0)
  );

  with gone as (
    delete from public.exocloud_backups
    where user_id = v_user and app = p_app
    returning object_path
  )
  select coalesce(array_agg(object_path), '{}') into v_paths from gone;

  return v_paths;
end;
$$;

revoke all on function public.exocloud_forget_app(text) from public, anon;
grant execute on function public.exocloud_forget_app(text) to authenticated;
