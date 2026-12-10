#!/bin/bash
# Build KabeCam.app vào thư mục build/
#   ./build.sh             chỉ build
#   ./build.sh --release   thêm dist/KabeCam-Mac.dmg và dist/KabeCam-Mac.zip để đưa lên GitHub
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

if [ "${1:-}" = "--release" ]; then
    mkdir -p dist
    rm -f dist/KabeCam-Mac.zip dist/KabeCam-Mac.dmg
    ditto -c -k --keepParent "$APP" dist/KabeCam-Mac.zip
    # Trong dmg có sẵn lối tắt Applications để kéo app vào.
    STAGE=$(mktemp -d)
    trap 'rm -rf "$STAGE"' EXIT
    ditto "$APP" "$STAGE/KabeCam.app"
    ln -s /Applications "$STAGE/Applications"
    hdiutil create -quiet -volname KabeCam -srcfolder "$STAGE" -format UDZO dist/KabeCam-Mac.dmg
    echo "Xong: $PWD/dist/KabeCam-Mac.dmg"
fi
