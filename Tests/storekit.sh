#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE="$(xcrun simctl list devices available -j | python3 -c '
import sys,json
r=json.load(sys.stdin)["devices"]
print(next(d["udid"] for runtime in sorted(r,reverse=True) if ".iOS-" in runtime for d in r[runtime] if d["name"].startswith("iPhone")))')"
echo "Testing on iOS simulator $DEVICE"
xcodebuild test -project InKumo.xcodeproj -scheme InKumo -configuration Debug \
  -destination "platform=iOS Simulator,id=$DEVICE" -parallel-testing-enabled NO \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 120 \
  -maximum-test-execution-time-allowance 180 \
  "$@"
