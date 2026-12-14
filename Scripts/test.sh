#!/bin/bash
# Run the encoder suite with either Xcode or standalone Apple Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")/.."
plugin="$(dirname "$(xcrun --find swiftc)")/../lib/swift/host/plugins/testing"
if [[ -e "$plugin/libTestingMacros.dylib" ]]; then
    exec xcrun swift test -Xswiftc -plugin-path -Xswiftc "$plugin" "$@"
else
    exec xcrun swift test "$@"
fi
