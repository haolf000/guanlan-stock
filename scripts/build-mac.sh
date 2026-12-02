#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
APP="dist/观澜.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Web" dist/swift-cache
swiftc -O -parse-as-library -target arm64-apple-macosx13.0 \
  -module-cache-path "$PWD/dist/swift-cache" \
  -import-objc-header native/Bridge.h \
  native/Models.swift native/Storage.swift native/MarketData.swift native/TechnicalAnalysis.swift native/ResearchCoverage.swift native/Research.swift native/AppController.swift native/Main.swift \
  -framework Cocoa -framework WebKit -framework UserNotifications -framework ServiceManagement -lsqlite3 \
  -o "$APP/Contents/MacOS/Guanlan"
cp native/Info.plist "$APP/Contents/Info.plist"
rsync -a --delete dist/web/ "$APP/Contents/Resources/Web/"
python3 scripts/make-icon.py
cp dist/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --deep --sign - --identifier local.guanlan.stock "$APP"
printf '已生成：%s\n' "$PWD/$APP"
