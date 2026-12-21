#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE="$(xcrun simctl list devices available -j | python3 -c '
import sys,json
r=json.load(sys.stdin)["devices"]
ios = [v for v in sorted(r, reverse=True) if ".iOS-" in v]
print("Installed iOS runtimes:", ios, file=sys.stderr)
if "-only-testing:InKumoUITests" not in sys.argv:
    preferred = ["26-1", "18-5", "26-2", "18-4"]
    ios.sort(key=lambda v: next((n for n, suffix in enumerate(preferred) if v.endswith(".iOS-"+suffix)), 99))
for runtime in ios:
    for d in r[runtime]:
        if d["name"].startswith("iPhone"):
            print("Selected", runtime, d["name"], file=sys.stderr)
            print(d["udid"])
            sys.exit()
sys.exit("Install an iPhone simulator to run these tests.")' "$@")"
echo "Testing on iOS simulator $DEVICE"
xcodebuild test -project InKumo.xcodeproj -scheme InKumo -configuration Debug \
  -destination "platform=iOS Simulator,id=$DEVICE" -parallel-testing-enabled NO \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 120 \
  -maximum-test-execution-time-allowance 180 \
  "$@"
