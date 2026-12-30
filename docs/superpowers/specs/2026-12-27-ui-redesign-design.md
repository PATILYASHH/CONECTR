# Redesign: every page fully visible, activity in one bar, all apps listed

Status: built 2026-12-27 on `feature/ui-redesign`, waiting for review.

Asked for: a new look, every page properly visible, the dashboard's activity
in a single bar instead of a big area, and every app that connects on the
Connections page.

## Goals

- Nothing cut off, covered or overflowing, on a small phone, sideways, or at
  Android's largest text size.
- The dashboard answers "is everything all right?" in one line.
- Connections lists every app that has Connector's side built in.

Not goals: any change to how backup, sync, sharing or sign-in work, and no
change on the Android side.

## Approaches

| | Trade-off |
|---|---|
| Fix each page by itself | Smallest change, but the same faults (covered buttons, no scrolling) come back with the next page |
| **One shared page layout, then the pages on top of it** (built) | Touches every page once; a new page is right from the start |
| New navigation and a new brand look | Biggest change; the black and white look and the four tabs weren't what was wrong |

## What it looks like

- **Colour:** black and white as before. Colour comes only from the apps'
  own icons, and red for trouble.
- **The logo as a sign:** its two rings linked mean connected, apart mean not
  connected (`LinkMark`).
- **Activity bar:** one slim bar on the dashboard. It shows the one thing
  that matters most, in this order: trouble, friend requests, an app waiting
  for the user, syncing, all backed up. "+2" counts the rest. A tap goes to
  it; the button beside it syncs.
- **Connections:** "Backup and sync" (XPENC, PLANR, FITNS), "Works through
  Connector" (ExoMaps, ORBTR), then AI apps. ExoMaps and ORBTR have a page
  that says what they pass on, whether it's on, and where the switch is.

## Pieces

- `AppPage` and `StepPage` (`lib/core/widgets/app_page.dart`): scroll, end
  above the navigation bar, keep clear of a camera cutout, and stay 640 wide
  at most. Every page uses one of them.
- `AppCatalog`: the five apps. One is added when it talks to Connector, not
  before.
- `AppFlows`: what ExoMaps and ORBTR pass on, told by the files their
  providers already keep.
- `Activity`: picks what the bar says.

## Checked by

`test/pages_fit_test.dart` opens every page on five phones (normal, small,
large text, largest text, sideways) and fails if anything overflows, is cut
off, or ends under the navigation bar. `test/activity_test.dart` and
`test/app_flows_test.dart` cover the bar and the two apps.
