# AI apps page: see what AI apps can read, and how old it is

Status: approved 2026-12-30, built on `beta`.

Why: XPENC's copy on the server was still demo data from a video shoot, two
days old, and AI apps quoted it. The AI apps page said "On, last shared 2 d
ago" with the same mark as fresh data, below the server address, so nothing
pointed at it.

## Goals

- The four apps that share with AI apps come first, one short status each.
- Data older than a day stands out, with the way to fix it: opening the app,
  because that is when it hands over new data.
- The Connections page says it in one line: "4 apps shared, 2 need opening".

Not goals: telling demo data from real data (Connector can't know), a change
to when the apps hand over data, ORBTR (it shares nothing with AI apps).

## Approaches

| | Trade-off |
|---|---|
| Only reword the old rows | Smallest, but the apps stay below the setup steps |
| **Apps first, setup after** (picked) | One page moves around; nothing new to find |
| A new tab for AI apps | A fifth tab for something looked at now and then |

## What a row says

| Phone | Row |
|---|---|
| Sent less than a day ago | "Sent 2 min ago" |
| Sent a day ago or more | "Sent 2 days ago", "Open it to send new data", Open |
| Handed over, not sent yet | "New data waiting to send" |
| Not shared | "Not shared", where the switch is, Open |
| Just turned off | "Sharing is off"; the next sync deletes the copy |
| App isn't on the phone | "Not on this phone", and whether AI apps still read an old copy |

## Pieces

- `lib/features/ai/ai_shares.dart`: reads the hand-over files (`AiAppState`),
  decides what a row says (`AiShare`), and sums up for Connections.
- `AppLine` (`app_row.dart`): the row of the Dashboard and Connections, now
  with room for a second line, used here too.
- Coming back to Connector reads it all again, and the page syncs, so a row is
  right again after its app was opened.

## Checked by

`test/ai_shares_test.dart` for every row above, and `test/pages_fit_test.dart`
for the page on five phones with fresh, old and no data.
