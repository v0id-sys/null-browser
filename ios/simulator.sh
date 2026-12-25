#!/bin/bash
set -euo pipefail
export IPHONEOS_DEPLOYMENT_TARGET=16.0
rustup target add aarch64-apple-ios-sim
device=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; print(next(d["udid"] for k,v in sorted(json.load(sys.stdin)["devices"].items(),reverse=True) if ".iOS-" in k for d in v if d["name"].startswith("iPhone")))')
xcrun simctl boot "$device"
cargo build --lib --target aarch64-apple-ios-sim
app=dist/sim/Alpine.app
mkdir -p "$app"
cp ios/Info.plist src/fill.js "$app/"
plutil -replace CFBundleSupportedPlatforms.0 -string iPhoneSimulator "$app/Info.plist"
xcrun swift ios/icon.swift "$app"
xcrun --sdk iphonesimulator swiftc -swift-version 5 -parse-as-library -target arm64-apple-ios16.0-simulator \
 -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" -import-objc-header ios/Core.h \
 ios/Browser.swift ios/Storage.swift target/aarch64-apple-ios-sim/debug/libalpine_core.a \
 -framework UIKit -framework Foundation -framework CoreGraphics -framework WebKit -framework Security -framework SystemConfiguration -liconv -lz -lc++ -o "$app/Alpine"
codesign -s - --force "$app"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
pid=$(xcrun simctl launch "$device" dev.v0id.alpine | awk '{print $NF}')
sleep 8
kill -0 "$pid"
xcrun simctl io "$device" screenshot dist/Alpine-iPhone.png
