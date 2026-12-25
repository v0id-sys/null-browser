#!/bin/bash
set -euo pipefail
export IPHONEOS_DEPLOYMENT_TARGET=16.0
rustup target add x86_64-apple-ios
device=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; print(next(d["udid"] for k,v in sorted(json.load(sys.stdin)["devices"].items(),key=lambda pair:("iOS-18" not in pair[0],pair[0])) if ".iOS-18" in k for d in v if d["name"].startswith("iPhone")))')
cargo build --lib --target x86_64-apple-ios
app=dist/sim/Alpine.app
mkdir -p "$app"
cp ios/Info.plist src/fill.js "$app/"
plutil -replace CFBundleSupportedPlatforms.0 -string iPhoneSimulator "$app/Info.plist"
xcrun swift ios/icon.swift "$app"
xcrun --sdk iphonesimulator swiftc -swift-version 5 -parse-as-library -target x86_64-apple-ios16.0-simulator \
 -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" -import-objc-header ios/Core.h \
 ios/Browser.swift ios/Storage.swift target/x86_64-apple-ios/debug/libalpine_core.a \
 -framework UIKit -framework Foundation -framework CoreGraphics -framework WebKit -framework Security -framework SystemConfiguration -liconv -lz -lc++ -Xlinker -dead_strip_dylibs -Xlinker -weak-lswiftWebKit -o "$app/Alpine"
xcrun otool -L "$app/Alpine"
xcrun nm -um "$app/Alpine" | grep swiftWebKit || true
codesign -s - --force "$app"
xcrun simctl boot "$device"
xcrun simctl status_bar "$device" override --time "9:41" || true
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
mkdir -p dist/debug
for run in 1 2; do
  xcrun simctl launch --stdout="$PWD/dist/debug/stdout-$run.txt" --stderr="$PWD/dist/debug/stderr-$run.txt" "$device" dev.v0id.alpine > dist/debug/process
  cat dist/debug/process
  pid=$(awk '{print $NF}' dist/debug/process)
  sleep 12
  xcrun simctl io "$device" screenshot dist/Alpine-iPhone.png || true
  if kill -0 "$pid";then
    sleep 4
    kill -0 "$pid" && exit 0
  fi
  cat dist/debug/stderr-* || true
  find "$HOME/Library/Logs/DiagnosticReports" -iname 'Alpine*' -type f -exec cp {} dist/debug/ \; || true
  head -c 3500 dist/debug/Alpine* || true
  sleep 10
done
xcrun simctl spawn "$device" log show --last 3m --style compact --predicate 'process == "Alpine"' | tail -70
exit 1
