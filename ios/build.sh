#!/bin/bash
set -euo pipefail
rustup target add aarch64-apple-ios
export IPHONEOS_DEPLOYMENT_TARGET=16.0
cargo build --release --lib --target aarch64-apple-ios
app=dist/ios/Payload/Alpine.app
mkdir -p "$app"
cp ios/Info.plist src/fill.js "$app/"
plutil -replace CFBundleVersion -string "${GITHUB_RUN_NUMBER:-1}.${GITHUB_RUN_ATTEMPT:-1}" "$app/Info.plist"
xcrun swift ios/icon.swift "$app"
xcrun --sdk iphoneos swiftc -swift-version 5 -Osize -parse-as-library -target arm64-apple-ios16.0 \
 -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" -import-objc-header ios/Core.h \
 ios/Browser.swift ios/Storage.swift target/aarch64-apple-ios/release/libalpine_core.a \
 -framework UIKit -framework Foundation -framework CoreGraphics -framework WebKit -framework Security -framework SystemConfiguration -liconv -lz -lc++ -Xlinker -dead_strip_dylibs -Xlinker -weak-lswiftWebKit -Xlinker -dead_strip -o "$app/Alpine"
xcrun otool -L "$app/Alpine"
xcrun nm -um "$app/Alpine" | grep swiftWebKit || true
if xcrun otool -L "$app/Alpine" | grep libswiftWebKit | grep -v weak; then echo "Unexpected swiftWebKit dependency"; exit 1; fi
plutil -lint "$app/Info.plist"
xcrun lipo "$app/Alpine" -verify_arch arm64
test -s "$app/Icon60@3x.png"
cd dist/ios
zip -qr v0id-Alpine-unsigned.ipa Payload
codesign --force --sign - --timestamp=none Payload/Alpine.app
codesign --verify --strict Payload/Alpine.app
zip -qr v0id-Alpine-resign.ipa Payload
unzip -tq v0id-Alpine-resign.ipa
shasum -a 256 *.ipa > iOS-SHA256SUMS.txt
