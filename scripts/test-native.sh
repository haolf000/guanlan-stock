#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist/swift-cache
swiftc -parse-as-library -target arm64-apple-macosx13.0 -module-cache-path "$PWD/dist/swift-cache" \
  -import-objc-header native/Bridge.h native/Models.swift native/Storage.swift native/MarketData.swift native/TechnicalAnalysis.swift native/ResearchCoverage.swift native/Research.swift tests/CoreTests.swift \
  -lsqlite3 -o dist/core-tests
dist/core-tests "$@"
