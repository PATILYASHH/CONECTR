-- EXOBACKUPS: ExoCloud keeps every app's backups — XPENC, PLANR, more to
-- come — side by side, each with its own latest and its own retention.
--
-- Paste into Supabase dashboard → SQL Editor → Run, once, after the
-- earlier migrations. Until it's run, Connector 1.6+ keeps backing up XPENC
-- the old way and tells PLANR that ExoCloud isn't ready yet.
--
-- Existing rows are XPENC's (the default below), so nothing moves and no
-- phone has to re-upload.

-- ---------------------------------------------------------------------------
-- Which app a backup belongs to.

alter table public.exocloud_backups
  add column app text not null default 'xpenc'
    constraint exocloud_backups_app check (app in ('xpenc', 'planr'));

create index exocloud_backups_user_app_created
  on public.exocloud_backups (user_id, app, created_at desc);

-- ---------------------------------------------------------------------------
-- Storage room for two apps: 10 committed each, plus uploads in flight.

drop policy "ExoCloud: upload to own folder" on storage.objects;

create policy "ExoCloud: upload to own folder"
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'exocloud'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and public.exocloud_object_count((select auth.uid())) < 40
  );

-- ---------------------------------------------------------------------------
-- exocloud_commit_app: exocloud_commit, per app. Commits an uploaded object
-- as p_app's new latest — only if p_app's latest is still p_replacing — and
-- keeps p_app's newest 10.

create function public.exocloud_commit_app(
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
  if p_app not in ('xpenc', 'planr') then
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

revoke all on function public.exocloud_commit_app(
  text, text, uuid, integer, text, text, timestamptz, text, text
) from public, anon;
grant execute on function public.exocloud_commit_app(
  text, text, uuid, integer, text, text, timestamptz, text, text
) to authenticated;

-- ---------------------------------------------------------------------------
-- Connector before 1.6 still calls exocloud_commit, for XPENC. Without
-- this it would compare against PLANR's backups too and see conflicts that
-- aren't there.

create or replace function public.exocloud_commit(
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
language sql
security definer
set search_path = ''
as $$
  select public.exocloud_commit_app(
    'xpenc', p_object_path, p_replacing, p_size_bytes, p_device_id,
    p_device_name, p_backup_modified_at, p_source_file, p_content_sha
  );
$$;
