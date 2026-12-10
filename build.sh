#!/bin/bash
# Build KabeCam.app vào thư mục build/
set -euo pipefail
cd "$(dirname "$0")"

APP=build/KabeCam.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Không ghi rõ phiên bản thì app chỉ chạy được trên macOS bằng hoặc mới hơn máy đang build.
swiftc -O -target "$(uname -m)-apple-macos12" Sources/*.swift -o "$APP/Contents/MacOS/KabeCam"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
echo "Xong: $PWD/$APP"
