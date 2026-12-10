#!/usr/bin/env bash
# Builds the apps and publishes them to Upskale's release bucket, where every
# installed copy finds them on its next update check (lib/core/updates).
#
#   UPSKALE_COMPANY_API_KEY=... scripts/release_apps.sh                 # all four
#   UPSKALE_COMPANY_API_KEY=... scripts/release_apps.sh manager kitchen # some
#
# The version is pubspec.yaml's (name+code): raise the +code before every
# release, since the control plane refuses one that isn't higher than the
# last, and Android would refuse to install it anyway. Notes for the release
# can be given in RELEASE_NOTES.
#
# UPSKALE_CONTROL_PLANE_URL points somewhere other than production.
set -euo pipefail

cd "$(dirname "$0")/.."

: "${UPSKALE_COMPANY_API_KEY:?Set UPSKALE_COMPANY_API_KEY (the control plane's COMPANY_BILLING_API_KEY).}"
control_plane="${UPSKALE_CONTROL_PLANE_URL:-https://upskale-backend-production.up.railway.app}"

version=$(grep -E '^version:' pubspec.yaml | head -1 | sed -E 's/^version:[[:space:]]*//')
version_name="${version%%+*}"
version_code="${version##*+}"
if [[ -z "$version_name" || -z "$version_code" || "$version_name" == "$version" ]]; then
  echo "pubspec.yaml's version must look like 1.2.3+45" >&2
  exit 1
fi

apps=("$@")
if [[ ${#apps[@]} -eq 0 ]]; then
  apps=(manager kitchen coordinator driver)
fi

for app in "${apps[@]}"; do
  case "$app" in
    manager|kitchen|coordinator|driver) ;;
    *) echo "Unknown app: $app (manager, kitchen, coordinator or driver)" >&2; exit 1 ;;
  esac
done

for app in "${apps[@]}"; do
  echo "==> Building $app $version_name ($version_code)"
  flutter build apk --release --flavor "$app"
  apk="build/app/outputs/flutter-apk/app-$app-release.apk"
  [[ -f "$apk" ]] || { echo "No APK at $apk" >&2; exit 1; }

  echo "==> Publishing $app"
  curl --fail-with-body --silent --show-error \
    -H "X-Company-Api-Key: $UPSKALE_COMPANY_API_KEY" \
    --form-string "version_code=$version_code" \
    --form-string "version_name=$version_name" \
    --form-string "notes=${RELEASE_NOTES:-}" \
    -F "apk=@$apk;type=application/vnd.android.package-archive" \
    "$control_plane/company/apps/$app/releases"
  echo
done

echo "Done. Devices pick the release up on their next check (at launch, on opening, and every 4 hours)."
