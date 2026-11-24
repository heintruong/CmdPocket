#!/bin/sh
# Run unit tests with Swift Testing from Command Line Tools (no Xcode/XCTest needed).
set -e
cd "$(dirname "$0")/.."
CLT=/Library/Developer/CommandLineTools
exec swift test -Xswiftc -plugin-path -Xswiftc $CLT/usr/lib/swift/host/plugins/testing \
  -Xswiftc -F -Xswiftc $CLT/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker $CLT/Library/Developer/Frameworks "$@"
