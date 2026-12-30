# CONECTR Privacy Policy

_Last updated: 30 December 2026_

CONECTR (shown on phones as "Connector") is an Android app made by
**ExoSynk Labs**. It is the optional online companion to the offline apps XPENC,
PLANR, ExoMaps and FITNS, and to any other app you add to it: it backs up the
backup file those apps write, syncs it between your phones, lets you share entries with friends, and lets AI apps
you connect read what you choose to share. This policy explains what CONECTR
handles, where it goes, and what it is never used for.

## The short version

- CONECTR only handles what your offline apps hand it: the **backup file** they
  export, and a summary for AI apps if you turn that on. It never opens an
  app's own database.
- For an app you add yourself, it handles the **newest file in the folder you
  pick**, and nothing outside that folder.
- Your backups go **where you choose**: your own Google Drive, your own GitHub
  account, or ExoCloud. ExoCloud backups are encrypted on your phone first, so
  ExoSynk Labs cannot read them.
- No ads, no analytics or tracking, and your data is never sold or shared for
  marketing.

## What CONECTR stores, and where

### Your account (Supabase)
To sign you in and connect you with friends, CONECTR uses
[Supabase](https://supabase.com) as its account service. It stores:

- your sign-in identity: the email address and name from Google, GitHub or
  email sign-in;
- the **username** (and optional display name) you choose, which friends use
  to find you;
- your **friend list** and friend requests;
- **shared entries** you create with friends (who owes whom, amount,
  currency, note, status) — visible only to you and that friend;
- your account settings, such as which backup destination you chose.

### Your backups — in the place you choose

- **Google Drive.** Backups are saved as files in an `EXOBACKUPS` folder in
  *your own* Google Drive, with a folder inside for each app. ExoSynk Labs has
  no copy.
- **GitHub.** Backups are saved to a private `EXOBACKUPS` repository in *your
  own* GitHub account. ExoSynk Labs has no copy.
- **ExoCloud.** Backups are stored by ExoSynk Labs (on Supabase Storage), but
  they are **encrypted on your phone** with AES-256-GCM before upload, using a
  key that exists only on your phones and in the recovery key you keep. We
  cannot decrypt them. Alongside each encrypted backup we keep: its size, the
  time it was uploaded, the name and a random id of the phone it came from,
  the name and time of the file the app wrote, and a fingerprint (hash) used to
  tell whether two backups are identical. ExoCloud keeps your newest 10
  backups and deletes older ones automatically.
  ExoMaps keeps its own backups in ExoCloud the same way, with the same key:
  your saved places, saved routes, location alarms, trips and map settings,
  encrypted on the phone. ExoMaps' My cloud data screen shows everything in
  them and can delete all of ExoMaps' backups at once.

**Apps you add yourself.** CONECTR uploads the newest file in the folder you
picked to your own Google Drive or GitHub account, into a folder with the
app's name. It goes there exactly as the app wrote it, along with its name and time and the name and a random id of your phone. It
doesn't look at what's in the file. These backups never go to ExoCloud, and the
list of apps you added stays on your phone.

### What you share with AI apps
Off until you turn it on, separately in each app (XPENC, PLANR, ExoMaps,
FITNS). Then that app gives CONECTR a summary, and CONECTR keeps the latest one
on Supabase so the AI apps **you** connect, such as Claude or ChatGPT, can read
it:

- **XPENC:** accounts, categories, about the last 400 days of transactions,
  budgets, Auto payments, upcoming dues, loans, goals, and what people owe or
  are owed. Trips, investments, payees and monthly totals only if you turn
  those on too.
- **PLANR:** reminders, lists and notes, and the alarms and routines you share.
- **ExoMaps:** saved places, location alarms, and trip numbers if you include
  them. Never your live location or your routes.
- **FITNS:** goals, the last 30 days of steps, calories, protein, water and
  sleep, two weeks of your food log, recent workouts, activities, walks and
  rides (numbers only), body weight, and your routines. Never photos, period
  dates, notes or where you went.

Unlike ExoCloud backups, these summaries are **not** end-to-end encrypted: an
AI app couldn't read them otherwise. Other accounts can't open them, and an AI
app can only once you've approved it. What it does with what it reads is up to
that app's own privacy policy.

What an AI app suggests is kept there too, along with your answer. Nothing it
suggests changes an app until you accept it on your phone, unless you told that
app to let some changes in without asking (XPENC and PLANR have a setting for
it). Turning the switch off in an app deletes that app's summary.

### Live prices for XPENC

Off until you turn it on in XPENC. XPENC then gives CONECTR the codes of the
funds and coins you matched your investments to. For funds, CONECTR downloads
AMFI's whole public price list, so AMFI isn't told which are yours. For coins it
asks CoinGecko, which sees which coins were asked for, what you typed to find
one, and your internet address. CONECTR keeps no record of what XPENC asked for.

### Between your apps, on the phone only
XPENC's dues go to PLANR, and ExoMaps' walks and rides (with their routes) to
FITNS, when you turn that on. CONECTR passes them across on the phone and
never uploads them.

### On your phone
Sign-in tokens, the ExoCloud key and sync status are kept in Android's
encrypted secure storage on the device.

## Google user data

When you choose Google sign-in or Google Drive, CONECTR asks Google for:

- **Your basic profile** (`openid`, `email`, `profile`) — only to sign you in
  to your CONECTR account.
- **`drive.file`** — access limited to files CONECTR itself creates. CONECTR
  uses it only to create the `EXOBACKUPS` folder and to save, list, read and
  delete the backup files in it. It cannot see any other file in your Drive.

Google Drive data is transferred directly between your phone and Google. It
is not sent to ExoSynk Labs' servers, not used for advertising, not sold, not
used to train AI or machine-learning models, and not read by people.

CONECTR's use and transfer of information received from Google APIs adheres
to the [Google API Services User Data
Policy](https://developers.google.com/terms/api-services-user-data-policy),
including the Limited Use requirements.

You can revoke CONECTR's access to your Google account at any time at
[myaccount.google.com/permissions](https://myaccount.google.com/permissions).

## What we never do

- Sell, rent or trade your data.
- Show ads or use advertising or analytics SDKs.
- Read your backups. (Drive and GitHub backups are in your own accounts;
  ExoCloud backups are encrypted with a key we never receive.)
- Share your data with anyone, except the AI apps you connect, the services
  named above that make CONECTR work (Supabase, and Google or GitHub when you
  choose them), or when required by law.

## Keeping and deleting your data

- **Sign out** in Settings to remove your sign-in, keys and connections from
  that phone.
- **Drive or GitHub backups** are yours: delete them in Google Drive or GitHub
  whenever you like.
- **AI summaries** are deleted when you turn sharing off in the app they came
  from. Disconnect an AI app at
  [conectr.exosynk.com/oauth/consent](https://conectr.exosynk.com/oauth/consent).
- **ExoCloud backups, AI apps' suggestions, your account, username, friends and
  shared entries** are kept until you ask us to delete them. To delete your account and everything
  stored with it, open a request on the project's
  [GitHub page](https://github.com/PATILYASHH/CONECTR/issues) or contact
  ExoSynk Labs through [exosynk.com](https://exosynk.com). We'll confirm it's
  your account before deleting.

## Security

Connections use HTTPS. Access to every account's data in Supabase is limited
to that account by row-level security. Security issues can be reported
privately as described in [SECURITY.md](SECURITY.md).

## Children

CONECTR is not directed at children under 13 and does not knowingly collect
their data.

## Changes

If this policy changes, the new version will be published here with a new
date. Material changes will also be mentioned in the app's release notes.

## Contact

ExoSynk Labs — [exosynk.com](https://exosynk.com) ·
[github.com/PATILYASHH/CONECTR](https://github.com/PATILYASHH/CONECTR)
