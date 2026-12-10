#!/usr/bin/env bash
# Builds the apps for Google Play: one signed .aab per app, without the
# self-updater (Play updates them; see lib/core/updates and src/play), into
# release/play/<version>/, with each app's R8 mapping file for the Play
# Console's deobfuscation upload.
#
#   scripts/build_play.sh                      # all four
#   scripts/build_play.sh manager driver       # some
#
# Signed with android/key.properties, the upload key. Raise pubspec.yaml's
# +code before each upload: Play refuses a version code it has seen.
set -euo pipefail

cd "$(dirname "$0")/.."

version=$(grep -E '^version:' pubspec.yaml | head -1 | sed -E 's/^version:[[:space:]]*//')
out="release/play/$version"
mkdir -p "$out"

apps=("$@")
if [[ ${#apps[@]} -eq 0 ]]; then
  apps=(manager kitchen coordinator driver)
fi

export UPSKALE_STORE=play
for app in "${apps[@]}"; do
  echo "==> $app $version for Google Play"
  flutter build appbundle --release --flavor "$app" --dart-define=UPSKALE_STORE=play
  cp "build/app/outputs/bundle/${app}Release/app-$app-release.aab" "$out/$app.aab"
  mapping="build/app/outputs/mapping/${app}Release/mapping.txt"
  [[ -f "$mapping" ]] && cp "$mapping" "$out/$app-mapping.txt"
done

echo "Built into $out:"
ls -la "$out"
