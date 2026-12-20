#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
BIN="$(mktemp -d)"
trap 'rm -rf "$BIN"' EXIT
xcrun --sdk macosx swiftc -swift-version 5 -target "$(uname -m)-apple-macosx13.0" InKumo/{Models,Salvo,Endpoint,KumoClient,RouterStore,AccessPolicy}.swift Tests/{AccessChecks,RouterTests}.swift -o "$BIN/checks"
"$BIN/checks"
