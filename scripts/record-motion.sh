#!/bin/bash
# Record a real navigation pass against local test fixtures.
set -euo pipefail
mkdir -p build/motion
dest=$(python3 scripts/ci_simulator.py native)
recorder=''
finish() {
  if [[ -n "$recorder" ]]; then kill -INT "$recorder" 2>/dev/null || true; wait "$recorder" || true; recorder=''; fi
}
trap 'finish; xcrun simctl delete "$dest" || true' EXIT
common=(-project Permuse.xcodeproj -scheme Permuse -destination "platform=iOS Simulator,id=$dest" -derivedDataPath "$PWD/build/motion/DerivedData" -parallel-testing-enabled NO)
xcodebuild build-for-testing "${common[@]}" -quiet
xcrun simctl status_bar "$dest" override --time '9:41'
xcrun simctl io "$dest" recordVideo --codec=h264 "$PWD/build/motion/walkthrough.mp4" > build/motion/recorder.log 2>&1 &
recorder=$!
xcodebuild test-without-building "${common[@]}" -only-testing:PermuseUITests/FolioNavigationUITests/testNavigationWalkthrough -quiet
finish
test -s build/motion/walkthrough.mp4
