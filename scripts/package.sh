#!/bin/bash
set -euo pipefail
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$repo_root"
: "${OUTPUT_DIR:=$repo_root/dist}"
if [[ "$OUTPUT_DIR" != /* ]]; then OUTPUT_DIR="$repo_root/$OUTPUT_DIR"; fi

status="$(git status --porcelain --untracked-files=all)"
if [[ -n "$status" ]]; then
  printf '%s\n' 'Refusing to package a dirty checkout. Commit or remove tracked and untracked changes first.' >&2
  git status --short >&2
  exit 1
fi

rev="$(git rev-parse HEAD)"
mkdir -p "$OUTPUT_DIR" build/package/Payload
OUTPUT_DIR="$(cd "$OUTPUT_DIR" && pwd -P)"
xcodebuild archive -project Permuse.xcodeproj -scheme Permuse -configuration Release -destination 'generic/platform=iOS' -archivePath "$repo_root/build/Permuse.xcarchive" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY='' DEVELOPMENT_TEAM=''
app=build/package/Payload/Permuse.app
# Copy the executable and resources, preserving modes. Remove any linker ad-hoc signature.
if [[ -e "$app" ]]; then rm -rf "$app"; fi
ditto --norsrc --noextattr build/Permuse.xcarchive/Products/Applications/Permuse.app "$app"
if codesign -d "$app/Permuse" 2>/dev/null; then codesign --remove-signature "$app/Permuse"; fi
if [[ -e "$app/_CodeSignature" || -e "$app/embedded.mobileprovision" ]]; then printf 'Unexpected signing material\n' >&2; exit 1; fi
ipa="$OUTPUT_DIR/Permuse-1.0.0-unsigned.ipa"
if [[ -f "$ipa" ]]; then rm "$ipa"; fi
(cd build/package && COPYFILE_DISABLE=1 zip -q -X -r "$ipa" Payload)
python3 scripts/verify_ipa.py "$ipa"
git archive --format=zip --prefix=permuse-ios/ --output="$OUTPUT_DIR/Permuse-1.0.0-source.zip" "$rev"
python3 scripts/verify_source.py "$OUTPUT_DIR/Permuse-1.0.0-source.zip" "$rev"
(cd "$OUTPUT_DIR" && shasum -a 256 Permuse-1.0.0-unsigned.ipa Permuse-1.0.0-source.zip > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
printf 'git=%s\nrun=%s\ntoolchain=%s\n' "$rev" "${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-local}/actions/runs/${GITHUB_RUN_ID:-local}" "$(xcodebuild -version | paste -sd ';' -)" > "$OUTPUT_DIR/BUILD.txt"
