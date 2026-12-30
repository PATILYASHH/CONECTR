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
| What the AI may change | **Propose, you approve.** Tools write `ai_requests` rows (`pending`). CONECTR brings them to the phone; XPENC/PLANR show each one and apply it only on the user's tap, then report `applied` / `rejected` / `failed`. Nothing changes unseen. In PLANR the user can allow a kind of change beforehand (`without`, below): PLANR then does it by itself and says so in a notification. Deleting always asks. |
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

`ownBudgets` (XPENC 1.6.9 on, and only while Budgets is shared): the user's
named budgets, `{"id", "name", "amount", "spent", "startDate?", "endDate?",
"renewsMonthly", "alertLevels", "note?", "categories": [{"categoryId",
"limit?", "spent"}]}`. Without it the server takes no budget changes.

XPENC 1.6.9 also sends what its user allows: `writes`
(`{"transactions": "auto", "goals": "ask"}`; a module that isn't there is
off, and the server refuses it), `without` (the actions it does without
asking, as PLANR's; XPENC does them when it's next opened, 20 a day at
most) and `taps` (`off`, `ask` or `auto`, for ORBTR's tags). `trips`,
`investments`, `payees` and `stats` are only there while shared; the server
reads them with `xpenc_more`.

Transactions: the last 400 days, at most 5,000 (newest first).
Archived accounts and deleted rows are left out.

`canSuggest`: `false` while "Let AI apps write" is off in XPENC; the server
then refuses `propose_xpenc_*`. Left out by older versions, which means on.
With no snapshot at all, they're refused too: CONECTR doesn't fetch
suggestions for an app that shares nothing.

`planr-ai` v1:

```json
{"format": "planr-ai", "version": 1, "updatedAt": 0,
 "actions": ["add_reminder", "add_alarm", "…"], "without": ["add_alarm"],
 "sees": {"reminders": true, "alarms": true, "names": false},
 "look": {"theme": "classic", "mode": "auto"},
 "lists":     [{"id": 1, "name": "XPENC", "colour": "orange"}],
 "reminders": [{"id": 4, "title": "Call bank", "notes": null, "dueAt": 0,
                "due": "2026-12-27T10:00+05:30", "allDay": false, "listId": null,
                "completed": false, "repeat": "none", "early": 30, "rings": true,
                "pinned": true, "xpenc": true}],
 "alarms":    [{"id": 1, "name": "Wake up", "time": "07:00", "days": [1, 2, 3, 4, 5],
                "on": true, "groupId": 1, "next": "2026-12-28T07:00",
                "snooze": 5, "snoozeTimes": 3, "volume": 70, "sound": "phone",
                "startQuietly": true, "readAloud": false, "vibrate": true,
                "pattern": "basic", "stopBySums": false, "planAfter": false}],
 "alarmGroups": [{"id": 1, "name": "Work", "on": true}],
 "routines":  [{"id": 1, "name": "Leaving home", "on": true, "running": false,
                "when": "You leave Home, Mon to Fri", "then": "Wi-Fi off, then show today's plan",
                "match": "all",
                "conditions": [{"type": "place", "place": "Home", "there": false, "metres": 150},
                               {"type": "days", "days": [1, 2, 3, 4, 5]}],
                "steps": [{"type": "wifi", "on": false}, {"type": "todays_plan"}],
                "putBack": true, "needs": ["Allow brightness and auto-rotate"]}],
 "routineKit": {"oneTap": ["wifi", "bluetooth"],
                "places": {"ready": true, "names": ["Home", "Office"]},
                "devices": [{"name": "JBL Flip", "playsSound": true}],
                "networks": ["Office"],
                "tags": {"ready": true, "names": ["Desk"]},
                "computer": {"ready": true}},
 "notes":     [{"id": 2, "title": "Ideas", "body": "…", "updatedAt": 0,
                "items": [{"text": "Socks", "done": true}], "pinned": true, "cut": true}]}
```

PLANR 0.9 writes only `lists`, `reminders` and `notes`, and only the first
fields of each. Everything after that is optional, so `version` stays 1:

- `actions`: what this PLANR can do. Missing: the four of 0.9
  (`add_reminder`, `update_reminder`, `complete_reminder`, `add_note`). The
  server offers nothing that the phone would drop, and says "ask the user to
  update PLANR" instead.
- `without`: the actions that PLANR does without asking. CONECTR doesn't
  announce those: PLANR says it itself once it is done. Only if one still
  waits ten minutes later does CONECTR announce it after all, because some
  phones don't let one app wake another. A routine with an `on_computer` step
  is always announced: PLANR asks before anything reaches beyond the phone.
- `sees`: what the user shares. What is off isn't in the snapshot. While
  `names` is off, a place, device, network or tag, and what a step opens on a
  computer, is a sign like `#1a2b3c4d` that only this PLANR understands; it
  can be sent back.
- `due`: `dueAt` by the phone's own clock, or a day alone when it lasts all
  day. `xpenc`: it comes from XPENC and can only be changed there.
- `days`: 1 = Monday … 7 = Sunday; an alarm for one day has `date` instead.
  `skips`: the ring that is left out.
- `routineKit`: what a routine can use on this phone, and what needs one tap
  from the user. `places.why`, `devicesWhy`, `tags.why` and `computer.why` say
  what is missing. Tags and computers need NFCC (now called ORBTR).
- `cut`: only the beginning of a long note is here.

Conditions: `time` (`at`, or `from` and `to`; `days?`), `days` (`days`),
`alarm_stopped` (`alarmId?`), `place` (`place`, `there?`, `metres?`),
`device` (`device`, `connected?`), `wifi` (`network`, `connected?`),
`charger` (`plugged?`), `nfc_tag` (`tag?`, without it any tag), `by_hand`
(alone).

Steps: `wifi`, `bluetooth`, `do_not_disturb`, `auto_rotate` (`on`),
`join_wifi` (`network`, `leaveAtEnd?`), `connect_device` (`device`), `sound`
(`mode` on/vibrate/off), `media_volume`, `brightness` (`percent`),
`alarm_group` (`group` or `groupId`, `on`), `message` (`text`),
`todays_plan`, `open_app` (`app`), `on_computer` (`command` as NFCC calls it:
`openUrl`, `launchApp`, `mediaPlayPause`, `mediaNext`, `toggleMute`,
`lockPc`, `sleepPc`, `screenshot`; `value` for the first two).

A password never goes in or out: `join_wifi` says only the network's name.

### Request actions (phase 2 applies them; phase 1 records them)

| App | Action | Payload |
|---|---|---|
| xpenc | `add_transaction` | `type` (expense/income/transfer), `amount` (minor), `date`, `accountId`, `toAccountId?`, `categoryId?`, `payee?`, `note?` |
| xpenc | `add_reminder` | `title`, `amount?`, `direction` (pay/receive), `dueDate`, `notifyDaysBefore?` |
| xpenc | `set_category_budget` | `categoryId`, `amount`, `alertLevels?`, `note?` |
| xpenc | `add_budget`, `update_budget` | `id`, `name`, `categories` (`categoryId`, `limit?`: added or given that limit), `removeCategoryIds`, `amount` (the total; without it, the limits' sum), `startDate` and `endDate` or `everyMonth`, `renewsMonthly`, `alertLevels`, `note` |
| xpenc | `add_account` · `add_loan` · `add_goal` | `name`, `type`, `balance` · `name`, `principal`, `emi?`, `ratePct?`, `tenureMonths?`, `startDate?` · `name`, `target`, `targetDate?` |
| xpenc | `add_person_entry` | `personId` or `person` (a name; made if new), `direction` (theyOwe/iOwe), `amount`, `date`, `dueDate?`, `accountId?`, `note?` |
| xpenc | `add_auto_rule` | `name`, `kind`, `amount`, `accountId`, `categoryId`, `frequency`, `startsOn` (today or later), `payee?`, `note?` |
| xpenc | `add_trip` | `name`, `startDate?`, `endDate?`, `budget?` |
| xpenc | `add_holding` · `update_holding_price` | `group`, `name`, `symbol?`, `quantity`, `buyPrice`, `currentPrice?`, `boughtAt`, `note?` · `id`, `price` (whole currency, not minor) |
| xpenc | `rename_payee` | `from`, `to` |
| planr | `add_reminder`, `update_reminder` | `id`, `title`, `notes`, `dueAt` (ms) or `date` or `noDate`, `allDay`, `listId` (null: none) or `list` (a name; made if it isn't there), `repeat`, `early` (minutes), `rings`, `pinned` |
| planr | `complete_reminder`, `reopen_reminder`, `delete_reminder` | `id` |
| planr | `add_list`, `update_list`, `delete_list` | `id`, `name`, `colour` |
| planr | `add_alarm`, `update_alarm` | `id`, `name`, `time`, `days` or `date`, `groupId` (null: none) or `group`, `on`, and the settings of `alarms` |
| planr | `set_alarm_enabled` · `skip_alarm` · `delete_alarm` | `id`, `on` · `id`, `skip`, `date` · `id` |
| planr | `add_alarm_group`, `update_alarm_group`, `set_alarm_group_enabled`, `delete_alarm_group` | `id`, `name`, `on` |
| planr | `add_routine`, `update_routine` | `id`, `name`, `match`, `conditions`, `steps`, `putBack`, `on` |
| planr | `set_routine_enabled` · `run_routine`, `stop_routine`, `delete_routine` | `id`, `on` · `id` |
| planr | `add_note`, `update_note` | `id`, `title`, `body` or `items`, `updatedAt` (of the note that was read) |
| planr | `append_note` · `pin_note`, `archive_note` · `delete_note` | `id`, `text` · `id`, `on` · `id` |
| planr | `set_look` | `theme`, `mode` |

In an update only what is given changes. The result says the id of what was
made or changed (`reminderId`, `listId`, `alarmId`, `groupId`, `routineId`,
`noteId`), or `error`.

Each request carries `summary`, one line the phone shows ("Add expense
₹450 at Zomato on 20 Dec, HDFC → Food").

### MCP tools

Read (`readOnlyHint`): `get_status`, `xpenc_accounts`, `xpenc_transactions`
(date range, account, category, search, type, limit), `xpenc_spending`
(totals by category / month / account / payee over a range), `xpenc_budgets`,
`xpenc_auto_rules`, `xpenc_loans_goals`, `xpenc_people`, `xpenc_dues`,
`xpenc_more` (trips, investments, payees, monthly stats),
`planr_reminders` (open/done, range, search, list), `planr_alarms`,
`planr_routines` (and what one can use on this phone), `planr_notes`
(search), `list_requests`.

Propose: `propose_xpenc_transaction`, `propose_xpenc_reminder`,
`propose_xpenc_budget`, `propose_xpenc_category_budget`,
`propose_xpenc_account`, `propose_xpenc_loan`, `propose_xpenc_goal`,
`propose_xpenc_person_entry`, `propose_xpenc_auto_rule`,
`propose_xpenc_trip`, `propose_xpenc_holding`, `propose_xpenc_holding_price`,
`propose_xpenc_payee_rename`,
`propose_planr_reminder`, `propose_planr_update`, `propose_planr_list`,
`propose_planr_alarm`, `propose_planr_alarm_change`,
`propose_planr_alarm_group`, `propose_planr_routine`,
`propose_planr_routine_change`, `propose_planr_note`,
`propose_planr_note_change`, `propose_planr_look`, `cancel_request`.

PLANR's are in `planr.ts`, apart from the server, so its tests cover them.
Unknown places, devices, ids and combinations are refused there at once, with
what would work, so that no suggestion waits on the phone for nothing. PLANR
checks everything again itself.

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
