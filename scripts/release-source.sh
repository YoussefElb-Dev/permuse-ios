# Build the source ZIP's verified blobs, independent of ignored local files.
prepare_release_source() {
  local dest="$1" rev="$2" changes
  changes=$(git status --porcelain --untracked-files=all)
  if [[ -n "$changes" ]]; then
    printf '%s\n' 'Release packaging requires a clean checkout. Commit or stash changes first:' "$changes" >&2
    return 1
  fi
  git archive --format=zip --prefix=permuse-ios/ --output="$dest/source.zip" "$rev"
  python3 -E scripts/verify_source.py "$dest/source.zip" "$rev"
  unzip -q "$dest/source.zip" -d "$dest"
  (cd "$dest/permuse-ios" && bash scripts/xcodegen.sh)
}
