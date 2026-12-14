// github-token-refresh: renews a GitHub sign-in that expired.
//
// A GitHub App with "Expire user authorization tokens" on (GitHub's default
// for new apps) gives Connector an access token that dies after 8 hours and
// a refresh token (ghr_…) that lasts 6 months. Renewing needs the app's
// client secret, which must never ship in the APK — so the phone sends its
// refresh token here, and this function does the swap with GitHub.
//
// Only signed-in Connector accounts can call it (Supabase checks the JWT
// before this runs), and only for their own GitHub account: the renewed
// token is checked against the GitHub identity on the caller's Supabase
// account before it's handed back.
//
// Deploy, once:
//   supabase secrets set GITHUB_CLIENT_ID=… GITHUB_CLIENT_SECRET=…
//   supabase functions deploy github-token-refresh
// (the same Client ID and secret as in Authentication → Providers → GitHub).
//
// Not needed for a GitHub OAuth App: its tokens don't expire, and Supabase
// hands back no refresh token, so the phone never calls this.

import { createClient } from "jsr:@supabase/supabase-js@2";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const clientId = Deno.env.get("GITHUB_CLIENT_ID");
  const clientSecret = Deno.env.get("GITHUB_CLIENT_SECRET");
  if (!clientId || !clientSecret) return json({ error: "not_configured" }, 501);

  // Who's asking: the caller's own Supabase user, from their JWT.
  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_ANON_KEY")!,
    { global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } } },
  );
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData.user) return json({ error: "not_signed_in" }, 401);
  const githubIdentity = userData.user.identities?.find((i) => i.provider === "github");
  if (!githubIdentity) return json({ error: "no_github_identity" }, 403);

  let refreshToken: unknown;
  try {
    ({ refresh_token: refreshToken } = await req.json());
  } catch {
    return json({ error: "bad_request" }, 400);
  }
  if (typeof refreshToken !== "string" || !refreshToken.startsWith("ghr_")) {
    return json({ error: "bad_request" }, 400);
  }

  const res = await fetch("https://github.com/login/oauth/access_token", {
    method: "POST",
    headers: { Accept: "application/json", "Content-Type": "application/json" },
    body: JSON.stringify({
      client_id: clientId,
      client_secret: clientSecret,
      grant_type: "refresh_token",
      refresh_token: refreshToken,
    }),
  });
  const body = await res.json().catch(() => ({}));
  // e.g. bad_refresh_token: spent, revoked or older than 6 months.
  if (!res.ok || body.error || typeof body.access_token !== "string") {
    return json({ error: body.error ?? "refresh_failed" }, 400);
  }

  // The renewed token must belong to the caller's own GitHub account.
  const me = await fetch("https://api.github.com/user", {
    headers: {
      Authorization: `Bearer ${body.access_token}`,
      Accept: "application/vnd.github+json",
      "User-Agent": "conectr-github-token-refresh",
    },
  });
  const githubUser = await me.json().catch(() => ({}));
  const data = githubIdentity.identity_data ?? {};
  const known = [data.provider_id, data.sub, githubIdentity.id]
    .filter((v) => v != null)
    .map(String);
  if (!me.ok || !known.includes(String(githubUser.id))) {
    return json({ error: "wrong_account" }, 403);
  }

  return json({
    access_token: body.access_token,
    refresh_token: body.refresh_token ?? null,
    expires_in: body.expires_in ?? null,
  });
});
