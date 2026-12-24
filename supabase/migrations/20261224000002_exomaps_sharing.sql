-- ExoMaps: live location sharing between ExoSynk friends.
--
-- Runs on the CONECTR Supabase project (the one ExoSynk account), after
-- CONECTR's migrations: it uses public.profiles and public.friendships.
-- Paste into Supabase dashboard -> SQL Editor -> Run, once. Re-running fails
-- on "already exists" instead of silently changing anything.
--
-- Privacy: locations are end-to-end encrypted on the phone (X25519 +
-- AES-256-GCM, see lib/sharing/share_crypto.dart). This database only ever
-- holds sealed boxes. It does see who shares with whom, from which phone,
-- and until when.

-- 1. Each phone's public key. Friends read them to seal locations for it.
create table public.exomaps_devices (
  user_id uuid not null references public.profiles (id) on delete cascade,
  device_id uuid not null,
  public_key text not null
    constraint exomaps_devices_key_length check (char_length(public_key) between 40 and 64),
  label text constraint exomaps_devices_label_length check (char_length(label) <= 60),
  updated_at timestamptz not null default now(),
  primary key (user_id, device_id)
);

-- 2. One sealed location per (sharer, friend, friend's phone), overwritten
--    as the sharer moves and deleted when sharing stops.
create table public.exomaps_shares (
  owner_id uuid not null references public.profiles (id) on delete cascade,
  owner_device uuid not null,
  viewer_id uuid not null references public.profiles (id) on delete cascade,
  viewer_device uuid not null,
  box text not null constraint exomaps_shares_box_length check (char_length(box) <= 2048),
  expires_at timestamptz not null,
  updated_at timestamptz not null default now(),
  primary key (owner_id, viewer_id, viewer_device),
  constraint exomaps_shares_not_self check (owner_id <> viewer_id)
);
create index exomaps_shares_viewer on public.exomaps_shares (viewer_id, viewer_device);

-- Friends, as CONECTR defines them: an accepted friendship row.
create function public.exomaps_are_friends(a uuid, b uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.friendships f
    where f.status = 'accepted'
      and ((f.requester_id = a and f.addressee_id = b)
        or (f.requester_id = b and f.addressee_id = a))
  );
$$;
revoke all on function public.exomaps_are_friends(uuid, uuid) from public, anon;
grant execute on function public.exomaps_are_friends(uuid, uuid) to authenticated;

alter table public.exomaps_devices enable row level security;
alter table public.exomaps_shares enable row level security;

revoke all on public.exomaps_devices from anon, authenticated;
grant select, insert, update, delete on public.exomaps_devices to authenticated;
revoke all on public.exomaps_shares from anon, authenticated;
grant select, insert, update, delete on public.exomaps_shares to authenticated;

create policy "Own devices"
  on public.exomaps_devices for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create policy "Friends read device keys"
  on public.exomaps_devices for select to authenticated
  using (public.exomaps_are_friends((select auth.uid()), user_id));

-- Only to a friend, only from yourself, at most a little over a day ahead
-- ("Until I stop" renews itself a day at a time).
create policy "Share with friends"
  on public.exomaps_shares for insert to authenticated
  with check (
    owner_id = (select auth.uid())
    and public.exomaps_are_friends(owner_id, viewer_id)
    and expires_at <= now() + interval '25 hours'
  );

create policy "Update own shares"
  on public.exomaps_shares for update to authenticated
  using (owner_id = (select auth.uid()))
  with check (
    owner_id = (select auth.uid())
    and public.exomaps_are_friends(owner_id, viewer_id)
    and expires_at <= now() + interval '25 hours'
  );

create policy "See your shares and those sent to you"
  on public.exomaps_shares for select to authenticated
  using (
    owner_id = (select auth.uid())
    or (viewer_id = (select auth.uid()) and expires_at > now())
  );

-- The sharer stops; the viewer can also remove what was shared with them.
create policy "Either side removes a share"
  on public.exomaps_shares for delete to authenticated
  using ((select auth.uid()) in (owner_id, viewer_id));

-- Unfriending stops sharing both ways at once.
create function public.exomaps_unfriend_stops_sharing()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  delete from public.exomaps_shares s
  where (s.owner_id = old.requester_id and s.viewer_id = old.addressee_id)
     or (s.owner_id = old.addressee_id and s.viewer_id = old.requester_id);
  return old;
end;
$$;

create trigger exomaps_unfriend_stops_sharing
  after delete on public.friendships
  for each row execute function public.exomaps_unfriend_stops_sharing();

-- Expired rows are already invisible to viewers; this clears them out.
-- With pg_cron enabled: select cron.schedule('exomaps-expired', '*/15 * * * *',
--   $$select public.exomaps_delete_expired()$$);
create function public.exomaps_delete_expired()
returns void
language sql security definer set search_path = ''
as $$
  delete from public.exomaps_shares where expires_at < now() - interval '1 hour';
$$;
revoke all on function public.exomaps_delete_expired() from public, anon, authenticated;

-- Live updates on the map while ExoMaps is open.
alter publication supabase_realtime add table public.exomaps_shares;
