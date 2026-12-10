#!/usr/bin/env bash
# Builds a business's own apps from its brand kit: its names, package names,
# icon and colour, signed with its key. The same script runs on a person's
# computer (Tillset runs it) and in the brand's own GitHub workflow.
#
#   scripts/build_brand.sh <brand.json> <icon.png> <aab|apk> [apps...]
#
# The apps default to every one the kit switches on. Output goes to
# release/brand/<version>/: <app>.aab or <app>.apk, and for an APK its
# <app>.json (version_code, version_name, sha256, size, notes), which is what
# the app's self-updater reads from the brand's GitHub release.
#
# From the environment, never from the kit:
#   KEYSTORE_PATH, KEYSTORE_PASSWORD, KEY_ALIAS, KEY_PASSWORD   the brand's key
#   GOOGLE_SERVICES_JSON_PATH   optional: the brand's Firebase project, for push
#   MAPS_API_KEY                optional: its Android Maps key
#   RELEASE_NOTES               optional: the notes for <app>.json
set -euo pipefail

cd "$(dirname "$0")/.."

if [[ $# -lt 3 ]]; then
  echo "usage: scripts/build_brand.sh <brand.json> <icon.png> <aab|apk> [apps...]" >&2
  exit 2
fi
kit=$1 icon=$2 kind=$3
shift 3
case "$kind" in aab|apk) ;; *) echo "kind must be aab or apk" >&2; exit 2 ;; esac
for name in KEYSTORE_PATH KEYSTORE_PASSWORD KEY_ALIAS KEY_PASSWORD; do
  if [[ -z "${!name:-}" ]]; then
    echo "$name is not set: a custom build is signed with the brand's own key." >&2
    exit 2
  fi
done

node tool/brand/apply.mjs "$kit" "$icon"
export BRAND_FILE="$PWD/build/brand/brand.json"

# The apps asked for, each checked against the four names; none means every
# one the kit switches on.
apps=()
for app in "$@"; do
  case "$app" in manager|kitchen|coordinator|driver) apps+=("$app") ;; *) echo "unknown app: $app" >&2; exit 2 ;; esac
done
if [[ ${#apps[@]} -eq 0 ]]; then
  mapfile -t apps < <(node -e '
    const kit = require(process.argv[1]);
    for (const [name, app] of Object.entries(kit.apps)) if (app.enabled) console.log(name);
  ' "$BRAND_FILE")
fi

# The brand's Firebase file goes where the google-services plugin looks for
# each app, and away again afterwards: it belongs to this build only.
placed=()
cleanup() { for file in "${placed[@]}"; do rm -f "$file"; done; }
trap cleanup EXIT
if [[ -n "${GOOGLE_SERVICES_JSON_PATH:-}" ]]; then
  for app in "${apps[@]}"; do
    dir="android/app/src/${app}Release"
    mkdir -p "$dir"
    cp "$GOOGLE_SERVICES_JSON_PATH" "$dir/google-services.json"
    placed+=("$dir/google-services.json")
  done
fi

maps=()
[[ -n "${MAPS_API_KEY:-}" ]] && maps=(-PMAPS_API_KEY="$MAPS_API_KEY")

version=$(grep -E '^version:' pubspec.yaml | head -1 | sed -E 's/^version:[[:space:]]*//')
out="release/brand/$version"
mkdir -p "$out"

# A Play build leaves the self-updater out, as Upskale's do.
if [[ "$kind" == aab ]] || grep -q '"UPSKALE_STORE": "play"' build/brand/defines.json; then
  export UPSKALE_STORE=play
fi

for app in "${apps[@]}"; do
  echo "==> $app $version ($kind)"
  if [[ "$kind" == aab ]]; then
    flutter build appbundle --release --flavor "$app" \
      --dart-define-from-file=build/brand/defines.json --dart-define=UPSKALE_STORE=play \
      ${maps[@]+"${maps[@]}"}
    cp "build/app/outputs/bundle/${app}Release/app-$app-release.aab" "$out/$app.aab"
    mapping="build/app/outputs/mapping/${app}Release/mapping.txt"
    [[ -f "$mapping" ]] && cp "$mapping" "$out/$app-mapping.txt"
  else
    flutter build apk --release --flavor "$app" \
      --dart-define-from-file=build/brand/defines.json \
      ${maps[@]+"${maps[@]}"}
    cp "build/app/outputs/flutter-apk/app-$app-release.apk" "$out/$app.apk"
    node -e '
      const { createHash } = require("crypto");
      const { readFileSync, statSync, writeFileSync } = require("fs");
      const [apk, out, version, notes] = process.argv.slice(1);
      const [name, code] = version.split("+");
      writeFileSync(out, JSON.stringify({
        version_code: Number(code), version_name: name,
        sha256: createHash("sha256").update(readFileSync(apk)).digest("hex"),
        size: statSync(apk).size, notes,
      }, null, 2) + "\n");
    ' "$out/$app.apk" "$out/$app.json" "$version" "${RELEASE_NOTES:-}"
  fi
  cp "build/brand/listing/$app/playstore-icon.png" "$out/$app-playstore-icon.png"
done

echo "Built into $out:"
ls -la "$out"
