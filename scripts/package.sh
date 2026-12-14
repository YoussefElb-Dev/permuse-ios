#!/bin/bash
set -euo pipefail
: "${OUTPUT_DIR:=$PWD/dist}"
rev=$(git rev-parse HEAD); mkdir -p "$OUTPUT_DIR" build/package/Payload
xcodebuild archive -project Permuse.xcodeproj -scheme Permuse -configuration Release -destination 'generic/platform=iOS' -archivePath "$PWD/build/Permuse.xcarchive" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY='' DEVELOPMENT_TEAM=''
app=build/package/Payload/Permuse.app
# Copy the executable and resources, preserving modes. Remove any linker ad-hoc signature.
if [[ -e "$app" ]]; then rm -rf "$app"; fi
ditto --norsrc --noextattr build/Permuse.xcarchive/Products/Applications/Permuse.app "$app"
ext="$app/PlugIns/PermuseShare.appex"
test -f "$ext/PermuseShare"
if codesign -d "$ext/PermuseShare" 2>/dev/null; then codesign --remove-signature "$ext/PermuseShare"; fi
if codesign -d "$app/Permuse" 2>/dev/null; then codesign --remove-signature "$app/Permuse"; fi
if [[ -e "$app/_CodeSignature" || -e "$app/embedded.mobileprovision" ]]; then printf 'Unexpected signing material\n' >&2; exit 1; fi
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Info.plist")
ipa="$OUTPUT_DIR/Permuse-$version-unsigned.ipa"
if [[ -f "$ipa" ]]; then rm "$ipa"; fi
(cd build/package && COPYFILE_DISABLE=1 zip -q -X -r "$ipa" Payload)
python3 scripts/verify_ipa.py "$ipa"
git archive --format=zip --prefix=permuse-ios/ --output="$OUTPUT_DIR/Permuse-$version-source.zip" "$rev"
python3 scripts/verify_source.py "$OUTPUT_DIR/Permuse-$version-source.zip" "$rev"
(cd "$OUTPUT_DIR" && shasum -a 256 "Permuse-$version-unsigned.ipa" "Permuse-$version-source.zip" > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
printf 'git=%s\nrun=%s\ntoolchain=%s\n' "$rev" "${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-local}/actions/runs/${GITHUB_RUN_ID:-local}" "$(xcodebuild -version | paste -sd ';' -)" > "$OUTPUT_DIR/BUILD.txt"
