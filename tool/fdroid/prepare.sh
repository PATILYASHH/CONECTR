#!/bin/sh
# Turns this checkout into F-Droid's version of Connector: the same app
# without google_sign_in, whose Android half is Google Play Services. That
# leaves no Google sign-in and no Google Drive; the app hides both by itself
# (`googleAvailableProvider`).
#
#   tool/fdroid/prepare.sh
#   flutter pub get --enforce-lockfile
#   flutter build apk --release --dart-define-from-file=tool/fdroid/dart_define.json
#
# It changes tracked files, so run it in a copy or a fresh clone. F-Droid's
# recipe and CI's "F-Droid build" job both run it (docs/fdroid/README.md).
set -eu
cd "$(dirname "$0")/../.."

cp tool/fdroid/google_auth.dart lib/core/google/google_auth.dart

awk '!/^  google_sign_in(_platform_interface)?:/' pubspec.yaml > pubspec.tmp
mv pubspec.tmp pubspec.yaml

# The packages only google_sign_in needs, a block each. The rest stays locked
# as it is; `pub get --enforce-lockfile` fails if this list falls behind.
awk '
  /^[^ ]/            { skip = 0 }
  /^  [a-z0-9_]+:$/  { skip = /^  google_(sign_in|identity_services)/ }
  !skip
' pubspec.lock > pubspec.tmp
mv pubspec.tmp pubspec.lock

if grep -rn 'google_sign_in' pubspec.yaml pubspec.lock lib; then
  echo 'google_sign_in is still in use (above).' >&2
  exit 1
fi
