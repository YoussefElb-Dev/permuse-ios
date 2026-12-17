#!/bin/bash
set -euo pipefail
if [[ $# != 2 || "$1" != --team-id || ! "$2" =~ ^[A-Z0-9]{10}$ ]]; then
  echo 'Usage: bash scripts/package-signed.sh --team-id ABCDE12345 (local export only)' >&2
  exit 2
fi
team="$2"
cd "$(dirname "$0")/.."
source scripts/release-source.sh
rev=$(git rev-parse HEAD)
work=$(mktemp -d "${TMPDIR:-/tmp}/permuse-signed.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
prepare_release_source "$work" "$rev"
mkdir -p build/signed
out=$(mktemp -d "$PWD/build/signed/${rev:0:12}.XXXXXXXX")
echo "Local archive and export: $out"
cd "$work/permuse-ios"
python3 scripts/signed_export.py options "$team" "$out/ExportOptions.plist"
xcodebuild archive -project Permuse.xcodeproj -scheme Permuse -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$work/DerivedData" -archivePath "$out/Permuse.xcarchive" \
  -allowProvisioningUpdates DEVELOPMENT_TEAM="$team" CODE_SIGN_STYLE=Automatic
xcodebuild -exportArchive -archivePath "$out/Permuse.xcarchive" -exportPath "$out/export" \
  -exportOptionsPlist "$out/ExportOptions.plist" -allowProvisioningUpdates
ipas=("$out/export/"*.ipa)
[[ ${#ipas[@]} == 1 && -f "${ipas[0]}" ]] || { echo 'Expected one exported IPA' >&2; exit 1; }
ditto -x -k "${ipas[0]}" "$work/exported"
python3 scripts/signed_export.py verify "$team" "$work/exported/Payload/Permuse.app"
(cd "$out/export" && shasum -a 256 ./*.ipa > SHA256SUMS)
printf 'git=%s\nteam=%s\ntoolchain=%s\n' "$rev" "$team" "$(xcodebuild -version | paste -sd ';' -)" > "$out/BUILD.txt"
echo "Verified local export: ${ipas[0]}"
