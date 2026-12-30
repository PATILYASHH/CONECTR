# CONECTR accounts move into ExoSynk

Decided Dec 24, 2026: every ExoSynk app signs in to one project, the
**Exosynk** Supabase project, and the **ExoSynk username always wins**. CONECTR
stops having a backend of its own.

- The plan: the "ExoSynk one account and sync plan" doc.
- The database side: `PATILYASHH/exosynk`, migration
  `supabase/migrations/070_conectr_home.sql` (CONECTR's tables, functions,
  rules and the `exocloud` bucket, plus `account_links`) and the move script
  `scripts/conectr-merge/` (dry run by default).
- From now on, CONECTR's database changes go in the exosynk repo's
  migrations, not `supabase/migrations/` here. The files here stay as the
  history of the old project.

## What changes in the app

- **Usernames:** the ExoSynk one is shown everywhere. New names follow
  ExoSynk's rule: a to z, 0 to 9 and _, 3 to 30 characters (was 20).
- **First sign-in:** ExoSynk makes a profile, with a username from the
  email, as soon as an account signs up, so most people never see the pick
  a username screen. An account with no email (some GitHub sign-ins) still
  picks one; picking updates that row instead of inserting it.
- **Friends:** `find_user` finds someone by their ExoSynk name, or by their
  old CONECTR name if nobody has that as an ExoSynk name.
- Nothing else: same tables, same functions, same rules, same bucket.

This code works against both projects, so it can ship before the move.

## Move day (week of Jan 5, after the XPENC launch)

Steps marked **Yash** need his own hands or his yes.

1. **Yash:** run the exosynk repo's "CONECTR → Exosynk move" workflow in dry
   run mode and read the counts.
2. **Yash:** run migration 070 on Exosynk, with FITNS added (next section),
   then the workflow in apply mode.
3. **Yash**, Exosynk dashboard: turn on GitHub sign-in (the GitHub OAuth app
   "XPENC CONECTR" gets Exosynk's callback URL added), add CONECTR's Google
   web client ID to the Google provider, add `conectr://login-callback` to
   the redirect allow list, turn on manual linking, and turn on the OAuth
   server with `https://conectr.exosynk.com/oauth/consent` as its consent page.
4. **Yash:** deploy `mcp` and `github-token-refresh` to Exosynk
   (`supabase functions deploy … --project-ref wiwbnbkfokfdjuubdegt`, `mcp`
   with `--no-verify-jwt`) and set `GITHUB_CLIENT_ID` / `GITHUB_CLIENT_SECRET`
   there.
5. `website/oauth/consent.html`: point `SUPABASE_URL` and the publishable key
   at Exosynk (two lines), and the MCP address in its text.
6. **Yash:** change the repo secrets `SUPABASE_URL` and `SUPABASE_ANON_KEY`
   to Exosynk's, raise `Username.maxNewLength` to 30 (the old project only
   takes 20), then publish a release. Everyone signs in once more and
   lands in the same account (same GitHub or Google account, same ID).
7. **Yash:** reconnect the CONECTR connector in Claude/ChatGPT at the new
   MCP address.
8. Leave the old CONECTR project as it is for 30 days, as the way back.

## FITNS came after 070

FITNS joined CONECTR after migration 070 was planned. Its database part is
`supabase/migrations/20261224000004_fitns.sql` here, because the old project
is still the one in use. Before move day, the exosynk repo's migrations need
the same three changes:

- `ai_snapshots`, `ai_requests` and `exocloud_backups` accept the app `fitns`.
- `exocloud_commit_app` and `exocloud_forget_app` take `fitns`.
- The `exocloud` bucket's upload rule allows 80 files for each account, not 60.

Without them Exosynk turns FITNS's rows away: new ones, and the ones the move
script copies.
