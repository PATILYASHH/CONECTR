# CONECTR on F-Droid

Everything needed to list CONECTR on [F-Droid](https://f-droid.org), modelled
on XPENC's listing, which F-Droid already accepted. F-Droid builds the app from
this repo itself and signs it with its own key.

**Not submitted yet.** The steps are [below](#submitting-it).

## What's different in F-Droid's version

F-Droid takes no app with Google Play Services in it. In CONECTR that's one
package, `google_sign_in`. [`tool/fdroid/prepare.sh`](../../tool/fdroid/prepare.sh)
takes it out before the build, which leaves:

| | GitHub's APK | F-Droid's |
|---|---|---|
| Sign in with Google | ✅ | ❌ sign in by email with the same address, or with GitHub |
| Back up to Google Drive | ✅ | ❌ ExoCloud or GitHub |
| Everything else | ✅ | ✅ |

An account that already backs up to Drive is told so when it opens CONECTR from
F-Droid, and can switch or go back to GitHub's APK. The choice counts for all
the account's phones.

## Checked against F-Droid's rules

| Rule | Status |
|---|---|
| Free license | ✅ MIT, and every package is MIT, BSD or Apache 2.0 |
| No Google Play Services, Firebase or trackers | ✅ once `prepare.sh` has run. CI's "F-Droid build" job checks the APK |
| No binaries in the repo | ✅ no `.jar`, `.aar`, `.so` or fonts |
| Builds from this repo alone | ✅ locked versions; the server's public address and key are in [`dart_define.json`](../../tool/fdroid/dart_define.json) |
| Tagged releases | ✅ `v*`, made by `release.yml` |
| Doesn't update itself | ✅ |

F-Droid shows two notes, "anti-features", on the app's page. The recipe declares
both, so the reviewer doesn't have to find them:

- **TetheredNet**: sign-in, friends and ExoCloud use our server, and another one
  can only be set when building the app.
- **NonFreeNet**: it can back up to GitHub and connect to Claude or ChatGPT.

## Where everything is

| What | Where |
|---|---|
| Name, summary, description | `fastlane/metadata/android/en-US/*.txt` |
| What's new, per release | `fastlane/metadata/android/en-US/changelogs/<version code>.txt` |
| Icon and screenshots | `fastlane/metadata/android/en-US/images/`, drawn by [`store_images_test.dart`](../../tool/fdroid/store_images_test.dart) |
| Recipe | [`metadata-com.yash.xpenc.conectr.yml`](metadata-com.yash.xpenc.conectr.yml), to be copied into F-Droid's own repo |
| Flutter version | the `flutter-version:` line in `.github/workflows/release.yml`, in single quotes |

F-Droid reads the texts and images from this repo, at each release's tag.

## Version codes

F-Droid gets one APK per kind of processor, each with its own code: the build
number in `pubspec.yaml` (after the `+`) times ten, plus 1, 2 or 3.

| Processor | `1.10.0+21` |
|---|---|
| armeabi-v7a | 211 |
| arm64-v8a | 212 |
| x86_64 | 213 |

`android/app/build.gradle.kts` sets them and the recipe's `VercodeOperation`
expects them; change both together. The APK on GitHub keeps the plain number.

## Submitting it

It has to come from the maintainer's own GitLab account, the one XPENC was
submitted with.

1. Release a version that has this folder in it, and see that CI's "F-Droid
   build" job passed for it.
2. In the recipe, fill in that version's `versionName`, `versionCode`s, `commit`
   (`git rev-parse v1.10.0^{commit}`), `CurrentVersion` and
   `CurrentVersionCode`. Delete the comments at the top.
3. In your fork of [fdroiddata](https://gitlab.com/fdroid/fdroiddata), make a
   branch `com.yash.xpenc.conectr` and add the recipe as
   `metadata/com.yash.xpenc.conectr.yml`.
4. Commit it as `New app: CONECTR`, push, and open a merge request. F-Droid's
   checks then lint the recipe and build the app.
5. Answer the reviewers. It can take from days to a couple of months. Once
   merged, the app shows up a few days later.

Two things worth doing first:

- **Email sign-in.** Without Google, more people will sign in by email, and
  Supabase's built-in mail server sends only a few emails an hour. Set up an
  SMTP server of our own in Supabase before the listing goes live.
- **Flutter's channel.** Releases are built with a beta version of Flutter,
  which a reviewer may question. Stable has since reached a version new enough
  for `pubspec.yaml`, so moving to it is an option; it hasn't been tried.

## With every release after that

F-Droid finds new `v*` tags and builds them by itself. In this repo:

- Add `changelogs/<code>.txt` for all three codes, with the same text. Only
  mention what F-Droid's version has.
- After a redesign, draw the screenshots again:
  `flutter test --update-goldens tool/fdroid/store_images_test.dart`
- A new package must have a free license and no Google Play Services in it.

## When it's live

- Add F-Droid to the README's Download section and to the website.
- Say there that Android won't update one version with the other, because they're
  signed with different keys. To change over: upload a backup, uninstall CONECTR,
  install the other one and sign in. With ExoCloud, have the recovery key ready.
