-- CONECTR for AI: what XPENC and PLANR share with AI apps, and the changes
-- AI apps propose. See docs/superpowers/specs/2026-12-23-ai-mcp-design.md.
--
-- Paste into Supabase dashboard → SQL Editor → Run, once, after the
-- earlier migrations. Until it's run, the `mcp` function answers every
-- tool with "CONECTR for AI isn't set up on the server yet".
--
-- Both tables are reached two ways, always as the signed-in user, so RLS
-- below is the whole access story:
--   - the phone (CONECTR, the user's normal session), and
--   - AI apps, through the `mcp` Edge Function, with an OAuth access token
--     Supabase issued for that user after they approved the app.

-- ---------------------------------------------------------------------------
-- Snapshots: one per user per app, replaced on every upload.

create table public.ai_snapshots (
  user_id uuid not null default auth.uid()
    references auth.users (id) on delete cascade,
  app text not null
    constraint ai_snapshots_app check (app in ('xpenc', 'planr')),
  data jsonb not null
    constraint ai_snapshots_size check (pg_column_size(data) <= 2 * 1024 * 1024),
  -- When the app built it (its own clock), and when it reached the server.
  app_updated_at timestamptz not null,
  uploaded_at timestamptz not null default now(),
  primary key (user_id, app)
);

alter table public.ai_snapshots enable row level security;

create policy "AI snapshots: read own"
  on public.ai_snapshots for select to authenticated
  using (user_id = (select auth.uid()));

-- Only the phone writes snapshots. An OAuth token from an AI app carries a
-- `client_id` claim; the user's own session doesn't.
create policy "AI snapshots: phone writes own"
  on public.ai_snapshots for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and (select auth.jwt() ->> 'client_id') is null
  );

create policy "AI snapshots: phone replaces own"
  on public.ai_snapshots for update to authenticated
  using (user_id = (select auth.uid()) and (select auth.jwt() ->> 'client_id') is null)
  with check (user_id = (select auth.uid()));

create policy "AI snapshots: phone deletes own"
  on public.ai_snapshots for delete to authenticated
  using (user_id = (select auth.uid()) and (select auth.jwt() ->> 'client_id') is null);

grant select, insert, update, delete on public.ai_snapshots to authenticated;

-- ---------------------------------------------------------------------------
-- Requests: a change an AI app proposes, applied only when the user accepts
-- it on the phone.

create table public.ai_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid()
    references auth.users (id) on delete cascade,
  app text not null
    constraint ai_requests_app check (app in ('xpenc', 'planr')),
  action text not null
    constraint ai_requests_action check (action ~ '^[a-z_]{3,40}$'),
  payload jsonb not null
    constraint ai_requests_payload_size check (pg_column_size(payload) <= 16 * 1024),
  -- One line the phone shows: "Add expense ₹450 at Zomato on 20 Dec".
  summary text not null
    constraint ai_requests_summary check (char_length(summary) between 3 and 300),
  status text not null default 'pending'
    constraint ai_requests_status
    check (status in ('pending', 'applied', 'rejected', 'failed', 'cancelled')),
  -- What the app reports back: the new row's id, or why it failed.
  result jsonb,
  -- Which AI app asked (the OAuth client), for the phone to show.
  client_id text default (auth.jwt() ->> 'client_id'),
  created_at timestamptz not null default now(),
  decided_at timestamptz
);

create index ai_requests_user_status on public.ai_requests (user_id, status, created_at desc);

alter table public.ai_requests enable row level security;

create policy "AI requests: read own"
  on public.ai_requests for select to authenticated
  using (user_id = (select auth.uid()));

-- Anyone signed in as the user (an AI app, or the phone) may propose; a
-- new request is always pending.
create policy "AI requests: propose own"
  on public.ai_requests for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and status = 'pending'
    and result is null
    and decided_at is null
  );

-- No update or delete grant: status changes go through ai_request_decide().
grant select, insert on public.ai_requests to authenticated;

-- At most 50 waiting per user, so a looping AI can't flood the phone.
create function public.ai_requests_limit() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if (select count(*) from public.ai_requests
      where user_id = new.user_id and status = 'pending') >= 50 then
    raise exception 'ai_requests_full'
      using hint = '50 AI suggestions are already waiting; accept or reject some on the phone.';
  end if;
  return new;
end $$;

create trigger ai_requests_limit before insert on public.ai_requests
  for each row execute function public.ai_requests_limit();

-- Moves a pending request on. The phone (no client_id) may set applied,
-- rejected or failed, with a result; an AI app may only cancel.
create function public.ai_request_decide(
  p_id uuid, p_status text, p_result jsonb default null
) returns public.ai_requests
language plpgsql security definer set search_path = '' as $$
declare
  from_ai boolean := (auth.jwt() ->> 'client_id') is not null;
  r public.ai_requests;
begin
  if auth.uid() is null then raise exception 'not_signed_in'; end if;
  if from_ai and p_status <> 'cancelled' then raise exception 'only_cancel'; end if;
  if not from_ai and p_status not in ('applied', 'rejected', 'failed', 'cancelled') then
    raise exception 'bad_status';
  end if;
  update public.ai_requests
     set status = p_status,
         result = case when from_ai then null else p_result end,
         decided_at = now()
   where id = p_id and user_id = auth.uid() and status = 'pending'
  returning * into r;
  if r.id is null then raise exception 'not_pending'; end if;
  return r;
end $$;

revoke execute on function public.ai_request_decide(uuid, text, jsonb) from public, anon;
grant execute on function public.ai_request_decide(uuid, text, jsonb) to authenticated;
