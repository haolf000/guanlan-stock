#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist/swift-cache
swiftc -parse-as-library -target arm64-apple-macosx13.0 -module-cache-path "$PWD/dist/swift-cache" \
  native/Models.swift tests/WebKitSmoke.swift -framework Cocoa -framework WebKit -o dist/webkit-smoke
dist/webkit-smoke "$PWD/dist/观澜.app"
