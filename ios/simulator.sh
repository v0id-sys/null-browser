#!/bin/bash
set -euo pipefail
export IPHONEOS_DEPLOYMENT_TARGET=16.0
rustup target add x86_64-apple-ios
device=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; print(next(d["udid"] for k,v in sorted(json.load(sys.stdin)["devices"].items(),key=lambda pair:("iOS-18" not in pair[0],pair[0])) if ".iOS-" in k for d in v if d["name"].startswith("iPhone")))')
cargo build --lib --target x86_64-apple-ios
app=dist/sim/Alpine.app
mkdir -p "$app"
cp ios/Info.plist src/fill.js "$app/"
plutil -replace CFBundleSupportedPlatforms.0 -string iPhoneSimulator "$app/Info.plist"
xcrun swift ios/icon.swift "$app"
xcrun --sdk iphonesimulator swiftc -swift-version 5 -parse-as-library -target x86_64-apple-ios16.0-simulator \
 -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" -import-objc-header ios/Core.h \
 ios/Browser.swift ios/Storage.swift target/x86_64-apple-ios/debug/libalpine_core.a \
 -framework UIKit -framework Foundation -framework CoreGraphics -framework WebKit -framework Security -framework SystemConfiguration -liconv -lz -lc++ -o "$app/Alpine"
codesign -s - --force "$app"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
pid=$(xcrun simctl launch "$device" dev.v0id.alpine | awk '{print $NF}')
sleep 8
kill -0 "$pid"
xcrun simctl io "$device" screenshot dist/Alpine-iPhone.png
