#!/bin/bash
# Record a real navigation pass against local test fixtures.
set -euo pipefail
dest=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; ds=json.load(sys.stdin)["devices"]; print(next(d["udid"] for r,devices in ds.items() if r.endswith("iOS-26-2") for d in devices if d["name"] == "iPhone 17 Pro"))')
mkdir -p build/motion
common=(-project Permuse.xcodeproj -scheme Permuse -destination "platform=iOS Simulator,id=$dest" -derivedDataPath "$PWD/build/motion/DerivedData" -parallel-testing-enabled NO)
xcodebuild build-for-testing "${common[@]}" -quiet
xcrun simctl bootstatus "$dest" -b
xcrun simctl status_bar "$dest" override --time '9:41'
xcrun simctl io "$dest" recordVideo --codec=h264 "$PWD/build/motion/walkthrough.mp4" > build/motion/recorder.log 2>&1 &
recorder=$!
finish() { kill -INT "$recorder" 2>/dev/null || true; wait "$recorder" || true; }
trap finish EXIT
xcodebuild test-without-building "${common[@]}" -only-testing:PermuseUITests/FolioNavigationUITests/testNavigationWalkthrough -quiet
finish; trap - EXIT
test -s build/motion/walkthrough.mp4
