#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/release-source.sh
rev=$(git rev-parse HEAD)
work=$(mktemp -d "${TMPDIR:-/tmp}/permuse-unsigned.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
prepare_release_source "$work" "$rev"
mkdir -p "${OUTPUT_DIR:=$PWD/dist}" build
OUTPUT_DIR=$(cd "$OUTPUT_DIR" && pwd)
archive="$PWD/build/Permuse.xcarchive"
cd "$work/permuse-ios"
xcodebuild archive -project Permuse.xcodeproj -scheme Permuse -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$work/DerivedData" -archivePath "$archive" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY='' DEVELOPMENT_TEAM=''
mkdir -p "$work/Payload"
app="$work/Payload/Permuse.app"
# Copy the executable and resources, preserving modes. Remove any linker ad-hoc signature.
ditto --norsrc --noextattr "$archive/Products/Applications/Permuse.app" "$app"
for name in PermuseShare PermuseWidgets; do
  binary="$app/PlugIns/$name.appex/$name"
  test -x "$binary"
  if codesign -d "$binary" 2>/dev/null; then codesign --remove-signature "$binary"; fi
done
if codesign -d "$app/Permuse" 2>/dev/null; then codesign --remove-signature "$app/Permuse"; fi
if [[ -e "$app/_CodeSignature" || -e "$app/embedded.mobileprovision" ]]; then printf 'Unexpected signing material\n' >&2; exit 1; fi
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Info.plist")
ipa="Permuse-$version-unsigned.ipa"
(cd "$work" && COPYFILE_DISABLE=1 zip -q -X -r "$ipa" Payload)
python3 -E scripts/verify_ipa.py "$work/$ipa"
mv "$work/$ipa" "$OUTPUT_DIR/$ipa"
mv "$work/source.zip" "$OUTPUT_DIR/Permuse-$version-source.zip"
(cd "$OUTPUT_DIR" && shasum -a 256 "Permuse-$version-unsigned.ipa" "Permuse-$version-source.zip" > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
printf 'git=%s\nrun=%s\ntoolchain=%s\n' "$rev" "${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-local}/actions/runs/${GITHUB_RUN_ID:-local}" "$(xcodebuild -version | paste -sd ';' -)" > "$OUTPUT_DIR/BUILD.txt"
