# CONECTR architecture

How CONECTR (the app is called **Connector** on your phone) works, and why.
For install and build steps, see the [README](../README.md).

## The split with XPENC

[XPENC](https://github.com/PATILYASHH/XPENC) is deliberately offline: no
`INTERNET` permission, no server, ever. Connector is a **separate** Android
app that holds everything that needs the network, so XPENC's codebase never
touches it.

```
XPENC (offline)                 Connector (online)              GitHub
──────────────────              ───────────────────              ──────
Settings → Backup      ──────▶  reads the JSON file        ──▶  XPENC-BACKUP
writes JSON to the              from the same shared             (private repo,
public "Download/                folder via Android SAF          owned by the
BACKUP XPENC" folder                                              user's own
                                                                   GitHub account)
takes the pulled       ◀──────  leaves the pulled backup   ◀──
backup in                       for XPENC (XpencProvider)
```

Connector never opens XPENC's private database. It only moves the backup
file XPENC already produces and already knows how to import. The two apps
agree on a folder and a small content provider, not on internals.

### Handing a pulled backup to XPENC

After a pull, `XpencInbox` (`lib/core/xpenc/xpenc_inbox.dart`) leaves the
backup in Connector's private storage, and `XpencProvider` (Kotlin) shares it
with XPENC alone. XPENC takes it in by itself and reports the import back the
same way. `SyncState.baseFileSha` records which file this phone's data is
built on, so XPENC can tell whether taking a backup in could lose anything.

Older XPENC versions use the manual route instead: **Import from file** in
XPENC, then **I've imported it** in Connector (or XPENC's "Tell Connector"
link, `lib/core/backup/import_links.dart`).

## XPENC dues for PLANR

PLANR (the planner) is offline like XPENC. Connector passes XPENC's upcoming
dues across to it, on the phone, so PLANR can keep one reminder per due.

```
XPENC                         Connector                       PLANR
─────                         ─────────                       ─────
"Send dues to PLANR"  ──▶  XpencProvider.call("dues")  ──▶  PlanrProvider.call("dues")
builds the feed            keeps xpenc/dues.json,           one reminder per due,
(dues_feed.dart)           notifies content://…planr        updated / removed on sync
```

- The feed (`format: "xpenc-dues"`, `version: 1`) holds only a stable key,
  kind, name, amount text, pay/receive and a date — no balances or accounts.
- `call("dues", null)` from XPENC (switch turned off) deletes the file;
  PLANR then removes its open XPENC reminders.
- `PlanrProvider` answers `com.exosynk.planr` alone: a certificate in
  `PLANR_CERTS`, or else the one the first PLANR install to ask was signed
  with (pinned with its install time; a reinstall re-pins). Debuggable
  Connector builds skip the check.
- If XPENC is uninstalled, the stored dues are dropped on PLANR's next read,
  so PLANR clears its open XPENC reminders.
- Nothing here touches the network.

## Places for PLANR's routines

A PLANR routine can start when the user arrives at a place, or joins a Wi-Fi
network by name. Android tells an app either only with the location
permission, which PLANR doesn't want. [ExoMaps](https://github.com/PATILYASHH/ExoMaps)
has it, so ExoMaps notices, Connector carries the answer over on the phone,
and PLANR runs the routine (`PlaceNews.kt`).

```
PLANR                          Connector                      ExoMaps
─────                          ─────────                      ───────
what its routines wait   ──▶  PlanrProvider "watch"    ──▶  ExomapsProvider
for: place ids and            keeps planr/watch.json,       "watchList", read at
distances, Wi-Fi names        notifies content://…          each look around
                              exomaps/watch
"places", when it is     ◀──  keeps exomaps/places.json ◀── "places": id and name,
woken or opens                and presence.json, and         once the user turned
                              wakes PLANR for news           "Tell PLANR when I
                                                             arrive or leave" on
                                                         ◀── "presence": there or
                                                             not, since when
```

- `call("watch", json)` from PLANR: `{"version":1,"places":[{"id":"…",
  "metres":150}],"wifi":["Office"]}`, only for routines that are switched on.
  Kept as it came, because PLANR compares it to see whether CONECTR still
  knows it.
- `call("places", json)` from ExoMaps: `{"version":1,"places":[{"id":"…",
  "name":"Home"}]}`. Null (switch turned off) deletes the names and the news.
- `call("presence", json)` from ExoMaps: `{"version":1,"at":ms,"places":
  [{"id":"…","metres":150,"there":true,"since":ms}],"wifi":[{"name":"Office",
  "on":true}]}`, one entry for each thing asked. Without `there` or `on`,
  ExoMaps is looking but can't tell yet. It answers `ok: false` while there
  are no names, so nothing is kept without the user's yes; ExoMaps then sends
  the names again.
- `call("places")` from PLANR answers `{json, watch}`: the names with the last
  presence under `news`, and the list last asked for.
- `at` is when ExoMaps looked. It looks at least once an hour; PLANR doesn't
  trust news older than two hours, and ends a routine that ran on it.
- Only the fields above are kept, so no coordinates, addresses or accuracy
  pass through, and of the news only what a routine asks for at that moment.
  What an app said goes when it's uninstalled.
- None of this is uploaded. AI apps get PLANR's routines from PLANR, and
  place names only if the user allows that there.

### Waking PLANR

PLANR isn't kept running, so Connector wakes it when there is something to
hear (`PlanrDoor.kt`): `call("wake", "places" | "ai")` on
`content://com.exosynk.planr.wake`, if that provider belongs to PLANR. The
call carries nothing. PLANR reads the news from `PlanrProvider` itself, and
may do so before the call returns, so no lock is held during it.

- `places`: the names changed, or the news says something else than before.
  News that only confirms the last isn't worth waking an app for.
- `ai`: an AI app suggested something new. PLANR may be allowed to do it
  without asking, which can't wait until the user opens it.

## FITNS

FITNS (workouts, food, steps) is offline too. Connector does three things for
it, all through `FitnsProvider`, which answers `com.trakvrs.fitns` alone,
checked by certificate (`FITNS_CERTS`) in the same way as PLANR.

- **Backups** (`FITNS BACKUP`, `DDMMYYFITNSBACKUP.json`) follow the same sync
  rules as XPENC's. FITNS asks for a pulled backup (`pendingBackup`), reads it
  from `/pending-backup`, and reports the import (`confirmImport`).
- **AI apps.** FITNS hands over a summary (`aiSnapshot`, format `fitns-ai`):
  goals, 30 days of totals, two weeks of food, recent training and weight.
  Suggestions come back with `aiRequests`, and FITNS shows each one on its
  home screen until the user adds or dismisses it. Turning the switch off
  sends `null`, which deletes the summary here and on the server.
- **ExoMaps' walks and rides.** Passed across on the phone, like the dues:

```
ExoMaps                        Connector                     FITNS
───────                        ─────────                     ─────
"Share walks and rides  ──▶  ExomapsProvider.call      ──▶  FitnsProvider /trips
with FITNS"                  ("trips", {file})              distance, speed along
builds the file              keeps exomaps/trips.json       the way, nearby places
```

- The file (`format: "exomaps-trips"`) comes as a read-only file descriptor
  and is copied as a stream, at most 24 MB, because a year of routes doesn't
  fit in one call between apps.
- `call("trips")` without a file (switch turned off) deletes it. So does
  uninstalling ExoMaps, on FITNS's next read.
- Routes never leave the phone. AI apps get a trip's numbers from FITNS, and
  nothing about where it went.

## NFCC: NFC tags that log into XPENC and FITNS

NFCC has been called [ORBTR](https://github.com/PATILYASHH/ORBTR) since its
1.8, and Connector's pages say so. Its package name, `NfccProvider` and
`filesDir/nfcc/` keep the old name, and so does this section. It turns an NFC sticker into a
shortcut. A tag set up as a **CONECTR log** asks for an expense in XPENC,
food in FITNS or water in FITNS when it's tapped. NFCC never writes into
either app: a tap becomes the same kind of suggestion an AI app makes
(`ai_requests`), and XPENC or FITNS applies it only when the user taps
Accept. From 1.6.9, XPENC has its own switch for tags, which can also let them
in without asking (`taps` in its AI snapshot).

```
NFC tag ─tap─▶ NFCC ──call("propose")──▶ NfccProvider (CONECTR)
                                            │ checks it against the app's
                                            │ AI snapshot, keeps it in
                                            ▼ filesDir/nfcc/outbox/
                                         AI sync ──insert──▶ ai_requests
                                            │                    │
                                            ▼                    ▼
                         XPENC / FITNS ◀── requests.json ◀── pending
                         (Accept / Reject, or the notification's buttons)
```

- `call("status")` tells NFCC whether XPENC and FITNS share with CONECTR,
  and lists XPENC's accounts and categories so a tag can be set up with them.
- `call("propose", json)` takes one log: `xpenc/add_transaction` (expense or
  income), `fitns/add_food` or `fitns/add_water`, with the same payload as
  the `mcp` function's tools, checked the same way. At most 30 wait to go out.
- Each tap gets its id on the phone, so a round that sends it twice still
  makes one suggestion (the server answers the repeat with 409).
- Offline, taps wait in the outbox and go out with the next AI sync.
- Only `com.nfccontrol.nfcc_mobile` may call it; its certificate is pinned
  on first use, since NFCC's builds are signed by whoever builds them.

## Apps the user adds

Any app that saves backup files to a folder can be backed up (Connections →
**Add another app**). Connector knows only the name the user typed and the
folder they picked; there's no provider, no handover and no check of who wrote
a file. `SyncApp.added` (`lib/core/apps/sync_app.dart`) makes one, and it then
follows the same [sync rules](#sync-rules) as XPENC.

- **The name is the identity.** It's all two phones have in common, so its id
  and its cloud folder (`EXOBACKUPS/<NAME> BACKUP`) come from it, whatever its
  capitals. On another phone the app is added again under the same name.
- **Which file.** The newest in the folder, whatever it's called, except
  hidden ones, empty ones, ones still being written (`.tmp`, `.part`, …) and
  the one Connector leaves there itself. That's why two apps can't share a
  folder.
- **At most 25 MB** (`SyncApp.maxAddedBackupBytes`). The whole file is held in
  memory, in a background job Android ends when it uses too much. A larger
  one is refused before it's read.
- **Coming back.** A pulled backup is saved in the same folder as
  `CONNECTOR <name>` with the ending the file had on the other phone. The user
  restores it in the app and taps **I've imported it**; until then this phone
  uploads nothing, as with an older XPENC.
- **Not in ExoCloud**, which is kept by ExoSynk Labs for its own apps. With
  ExoCloud chosen, the app's page says to switch to Google Drive or GitHub.
- On GitHub the file is always called `backup`, with no ending, because the
  history goes by path and the kind of file may change. Its real name is in
  the commit's `Connector-*` lines. Drive keeps the newest 30.
- **Removing it** forgets the app on that phone. Its backups stay where they
  are.

## Without Google Play Services

Google sign-in and Drive need Google Play Services, which F-Droid doesn't
allow. `tool/fdroid/prepare.sh` takes `google_sign_in` out of a checkout and
puts a stand-in in place of `google_auth.dart`. The app hides what then can't
work (`googleAvailableProvider`), the same as in a build with no
`GOOGLE_WEB_CLIENT_ID`. An account that already backs up to Drive is told to
switch, or to install the version from GitHub. More in
[`docs/fdroid`](fdroid/README.md).

## Auth

- Sign-in is "Sign in with GitHub", handled entirely by **Supabase Auth**.
- The GitHub OAuth Client ID **and Secret** live in the Supabase dashboard
  (Authentication → Providers → GitHub), not in the app. Only Supabase's
  server does the code exchange.
- On sign-in, Supabase hands the app a GitHub `provider_token` **once**, in
  the redirect, and never re-issues it. `AuthService` stores it immediately
  with `flutter_secure_storage`. Everything else (creating the repo, reading
  and writing the backup) uses that token directly against the GitHub REST
  API.
- The `repo` scope is requested so the token can create and write the private
  `XPENC-BACKUP` repo under the user's own account.
- A single `401` from GitHub isn't trusted. It's retried with any token saved
  meanwhile and confirmed with `GET /user` before the app asks the user to
  reconnect.

## Sync rules

Uploads are **fast-forward only**, never a merge. A phone uploads only if
GitHub's backup is one it already has: its own last upload, or one it pulled
and XPENC confirmed importing.

- File times aren't trusted. XPENC's auto-backup runs whenever XPENC opens,
  so a phone with week-old data writes a brand-new file of it just before
  importing the other phone's backup.
- Each commit records the phone in `Connector-*` trailer lines.
- When GitHub's backup is another phone's, this phone pulls it and holds its
  own uploads until XPENC imports it or the user picks **Keep this phone's
  instead**.
- Connector only uploads files XPENC named itself (`DDMMYYXPENCEBACKUP.json`),
  so it never pushes a restored copy back up.

The rules live in `lib/core/backup/sync_rules.dart`, with tests in
`test/sync_rules_test.dart`.

**Auto-sync** (Settings → Auto-sync) runs as a WorkManager job: every ~15 min
for "After every new backup", otherwise hourly, and whenever Connector
opens.

## Friends and shared entries

Backed by the Supabase tables in [`supabase/migrations/`](../supabase/migrations),
all with Row Level Security.

- **Finding people** is exact-username only (`find_user`). Connector never
  lists or suggests anyone.
- **Requests** go through `send_friend_request`. Asking someone who already
  asked you makes you friends at once. Only the person asked can answer
  (`respond_friend_request`). Cancelling and unfriending delete the row.
- **Declining is quiet**: the sender keeps seeing "Requested".
- **Live**: the Friends tab listens to Realtime while Connector is open.
- **Shared entries** are a ledger between two friends that is the same on
  both sides. The creator proposes an entry, and only the other side accepts
  or rejects it. Accepted entries never change; a mistake is fixed with a
  correcting entry. Entries are made and answered in XPENC; Connector syncs
  them (`lib/core/shared/`) and shows the balance per friend.

Design docs: [`docs/superpowers/specs/`](superpowers/specs).

## Not built yet

- **Encryption for Drive and GitHub.** ExoCloud backups are encrypted on the
  phone; Drive and GitHub ones are still kept as the app wrote them, in the
  user's own account. The same ExoCloud key could cover them — or XPENC's master
  recovery phrase, rather than a second secret for the user to manage.
- **Starting ExoCloud over without the recovery key.** Losing every phone
  and the recovery key leaves the old backups unreadable, and there's no
  "start fresh" yet: it needs a server function to clear the account's
  ExoCloud rows, since phones can't delete them.
- **ExoCloud billing.** Free during beta, capped at the newest 10 backups of
  up to 10 MB each. A paid tier would raise those caps.
- **Telling a closed phone about a destination switch.** Each phone follows
  a switch the next time Connector opens on it; until then its background
  job keeps using the old destination.
- **Whole folders.** Of an app the user adds, only the newest file goes up. An
  app that spreads one backup over several files can't be backed up.
- **Merging.** Two phones with *different* new data can't be combined; one
  side has to win.
- **Instant pull and push notifications.** A new backup or friend request is
  noticed on the next auto-sync or when Connector opens, not the moment it
  happens. That would need a server sending push notifications.
