# CONECTR for AI: an MCP server for XPENC and PLANR

Status: approved 2026-12-23 (decisions below), phase 1 in progress.

Claude, ChatGPT and other AI apps connect to CONECTR as an MCP server. They
read what XPENC and PLANR choose to share, answer questions about it, and
propose changes — a transaction, a reminder — that only happen once the
user accepts them on the phone. XPENC and PLANR stay offline; CONECTR is
still the only app that goes online.

## Decisions

| Question | Decision |
|---|---|
| How the AI reads | **Snapshot upload.** XPENC and PLANR each hand CONECTR an "AI snapshot" (opt-in switch in each app, off by default). CONECTR uploads it to `ai_snapshots` after each change. The AI reads it any time, even with the phone off. |
| Privacy of snapshots | Stored readable on the server (not end-to-end like ExoCloud), only the owner can read them (RLS), deleted when the switch goes off or the account is deleted. The website and both apps say so next to the switch. |
| What the AI may change | **Propose, you approve.** Tools write `ai_requests` rows (`pending`). CONECTR brings them to the phone; XPENC/PLANR show each one and apply it only on the user's tap, then report `applied` / `rejected` / `failed`. Nothing changes unseen. |
| Which AI apps | Claude (claude.ai, desktop, mobile, Claude Code), ChatGPT and any MCP client. All sign in through **Supabase's OAuth 2.1 server** with dynamic client registration; the user approves each AI app on a consent page. |
| Where the server runs | Supabase Edge Function `mcp` (Streamable HTTP, stateless), next to `github-token-refresh`. URL: `https://<ref>.supabase.co/functions/v1/mcp`. |
| Consent page | `https://conectr.exosynk.com/oauth/consent` — a static page on the website using supabase-js (sign in with Google, email code or GitHub, then Approve / Deny). |

## Pieces

```
AI app ──OAuth──▶ Supabase Auth (OAuth 2.1 server) ◀── consent page (website)
   │ bearer token
   ▼
Edge Function `mcp`  ── reads ai_snapshots, writes ai_requests (RLS: own rows)
   ▲                          ▲
   │                          │ upload snapshot / fetch + answer requests
   └──────────────────── CONECTR (phone) ◀─▶ XPENC / PLANR (content providers)
```

### Database (`20261223000001_ai_mcp.sql`)

- `ai_snapshots (user_id, app, data jsonb, app_updated_at, uploaded_at)`,
  primary key `(user_id, app)`; `app in ('xpenc','planr')`; `data` ≤ 2 MB.
  Select / insert / update / delete own rows.
- `ai_requests (id, user_id, app, action, payload jsonb, summary, status,
  result, client_name, created_at, decided_at)`; `status in ('pending',
  'applied','rejected','failed','cancelled')`. The AI (any of the user's
  tokens) may insert `pending` rows and cancel its own pending ones; the
  phone moves them on. At most 50 pending per user (trigger).

### Snapshot formats (handed over by the apps)

Money is in minor units (paise, cents) with an ISO currency, as XPENC
stores it. Dates are `YYYY-MM-DD`, times epoch ms.

`xpenc-ai` v1:

```json
{"format": "xpenc-ai", "version": 1, "updatedAt": 0, "currency": "INR",
 "canSuggest": true,
 "accounts":     [{"id": 1, "name": "HDFC", "type": "bank", "balance": 1250000, "currency": "INR"}],
 "categories":   [{"id": 3, "name": "Food", "kind": "expense", "parent": null}],
 "transactions": [{"id": 9, "date": "2026-12-20", "type": "expense", "amount": 45000,
                   "accountId": 1, "toAccountId": null, "categoryId": 3,
                   "payee": "Zomato", "note": null, "tags": ["work"]}],
 "budgets":      [{"categoryId": 3, "amount": 800000, "period": "monthly", "spent": 450000}],
 "autoRules":    [{"id": 5, "name": "Netflix", "kind": "expense", "amount": 64900,
                   "frequency": "monthly", "nextDue": "2027-01-05", "accountId": 1,
                   "toAccountId": null, "active": true}],
 "loans":        [{"accountId": 7, "name": "Home loan", "outstanding": 250000000,
                   "emi": 2500000, "ratePct": 8.5, "tenureMonths": 240, "startDate": "2024-04-10"}],
 "goals":        [{"accountId": 8, "name": "Trip", "saved": 3000000, "target": 10000000, "targetDate": "2027-05-01"}],
 "people":       [{"id": 2, "name": "Parth", "balance": -50000, "due": "2027-01-10"}],
 "dues":         [ /* the xpenc-dues feed's "dues" array */ ]}
```

Transactions: the last 400 days, at most 5,000 (newest first).
Archived accounts and deleted rows are left out.

`canSuggest`: `false` while "Suggest entries" is off in XPENC; the server
then refuses `propose_xpenc_*`. Left out by older versions, which means on.
With no snapshot at all, they're refused too: CONECTR doesn't fetch
suggestions for an app that shares nothing.

`planr-ai` v1:

```json
{"format": "planr-ai", "version": 1, "updatedAt": 0,
 "lists":     [{"id": 1, "name": "XPENC"}],
 "reminders": [{"id": 4, "title": "Call bank", "notes": null, "dueAt": 0, "allDay": false,
                "listId": null, "completed": false, "repeat": "none"}],
 "notes":     [{"id": 2, "title": "Ideas", "body": "…", "updatedAt": 0}]}
```

### Request actions (phase 2 applies them; phase 1 records them)

| App | Action | Payload |
|---|---|---|
| xpenc | `add_transaction` | `type` (expense/income/transfer), `amount` (minor), `date`, `accountId`, `toAccountId?`, `categoryId?`, `payee?`, `note?` |
| xpenc | `add_reminder` | `title`, `amount?`, `direction` (pay/receive), `dueDate`, `notifyDaysBefore?` |
| planr | `add_reminder` | `title`, `notes?`, `dueAt` (ms) or `date` + `allDay`, `listId?` |
| planr | `complete_reminder` | `id` |
| planr | `update_reminder` | `id`, any of `title`, `notes`, `dueAt` |
| planr | `add_note` | `title`, `body` |

Each request carries `summary`, one line the phone shows ("Add expense
₹450 at Zomato on 20 Dec, HDFC → Food").

### MCP tools

Read (`readOnlyHint`): `get_status`, `xpenc_accounts`, `xpenc_transactions`
(date range, account, category, search, type, limit), `xpenc_spending`
(totals by category / month / account / payee over a range), `xpenc_budgets`,
`xpenc_auto_rules`, `xpenc_loans_goals`, `xpenc_people`, `xpenc_dues`,
`planr_reminders` (open/done, range, search), `planr_notes` (search),
`list_requests`.

Propose: `propose_xpenc_transaction`, `propose_xpenc_reminder`,
`propose_planr_reminder`, `propose_planr_complete`, `propose_planr_update`,
`propose_planr_note`, `cancel_request`.

Every answer says how old the snapshot is; with none, it says which
switch to turn on.

## Setup (once, by the owner)

1. Run `20261223000001_ai_mcp.sql` in the SQL editor.
2. Authentication → OAuth Server: enable, **Authorization Path**
   `/oauth/consent`, allow **dynamic client registration**.
3. Authentication → URL Configuration: Site URL
   `https://conectr.exosynk.com` (keep the app's redirect URLs in the allow
   list).
4. `supabase functions deploy mcp --no-verify-jwt`.
5. In Claude: Settings → Connectors → Add custom connector →
   `https://<ref>.supabase.co/functions/v1/mcp`.

## Phases

1. **Server** (this branch): migration, `mcp` function, consent page,
   setup docs. Testable with a hand-written snapshot row.
2. **Phone**: `XpencProvider.call("aiSnapshot", json)` /
   `PlanrProvider.call("aiSnapshot", json)` → upload; `call("aiRequests")`
   and `call("aiAnswer", id, {status, result})`; CONECTR fetches pending
   requests on sync and notifies the apps. XPENC and PLANR: the switch,
   the snapshot builder, and an "AI suggestions" inbox to accept or reject.
3. **Polish**: revoke AI apps from CONECTR's settings, per-app scopes,
   request notifications.
