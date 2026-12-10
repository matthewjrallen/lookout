#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

options=(--disable-sandbox --disable-xctest)
# Recent standalone CLT distributions can require registering their bundled test macros.
developer=$(xcode-select -p)
macros="$developer/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
if [[ "$developer" == */CommandLineTools && -f "$macros" ]]; then
    options+=(-Xswiftc -Xfrontend -Xswiftc -load-plugin-library -Xswiftc -Xfrontend -Xswiftc "$macros")
fi
swift test "${options[@]}" "$@"
