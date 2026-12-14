#!/bin/bash
# Build KabeCam.app vào thư mục build/
#   ./build.sh             chỉ build
#   ./build.sh --release   thêm dist/KabeCam-Mac.dmg và dist/KabeCam-Mac.zip để đưa lên GitHub
#   ./build.sh --private   gắn sẵn tài khoản trong .env -> dist/KabeCam-Mac-<BUILD_SUFFIX trong .env>.dmg
# Bản gắn sẵn tài khoản chứa mật khẩu: không đưa lên GitHub, không gửi cho người khác.
set -euo pipefail
cd "$(dirname "$0")"

if [ "${1:-}" = "--private" ] && [ ! -f .env ]; then
    echo "Chưa có .env. Chạy ./run.command và đăng nhập một lần trước."
    exit 1
fi

# make_dmg <app> <dmg>: trong dmg có sẵn lối tắt Applications để kéo app vào.
make_dmg() {
    ln -s /Applications "$(dirname "$1")/Applications"
    rm -f "$2"
    hdiutil create -quiet -volname KabeCam -srcfolder "$(dirname "$1")" -format UDZO "$2"
    echo "Xong: $PWD/$2"
}

APP=build/KabeCam.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Không ghi rõ phiên bản thì app chỉ chạy được trên macOS bằng hoặc mới hơn máy đang build.
swiftc -O -target "$(uname -m)-apple-macos12" Sources/*.swift -o "$APP/Contents/MacOS/KabeCam"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
echo "Xong: $PWD/$APP"

case "${1:-}" in
"") exit 0 ;;
--release|--private) ;;
*) echo "Không hiểu tuỳ chọn: $1"; exit 1 ;;
esac

# Bản đóng gói gắn sẵn ffmpeg để máy nhận không phải cài gì. Lần đầu phải build ffmpeg, mất vài phút.
[ -x vendor/ffmpeg ] || ./scripts/build-ffmpeg.sh

mkdir -p dist
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
PACKED="$STAGE/KabeCam.app"
ditto "$APP" "$PACKED"
cp vendor/ffmpeg "$PACKED/Contents/MacOS/ffmpeg"
cp Resources/ffmpeg-LICENSE.txt "$PACKED/Contents/Resources/"
codesign --force --sign - "$PACKED/Contents/MacOS/ffmpeg"
# Chỉ bản trong thư mục tạm có mật khẩu; build/KabeCam.app vẫn là bản sạch.
if [ "$1" = "--private" ]; then
    cp .env "$PACKED/Contents/Resources/account.env"
    chmod 644 "$PACKED/Contents/Resources/account.env"
fi
codesign --force --sign - "$PACKED"

if [ "$1" = "--release" ]; then
    rm -f dist/KabeCam-Mac.zip
    ditto -c -k --keepParent "$PACKED" dist/KabeCam-Mac.zip
    make_dmg "$PACKED" dist/KabeCam-Mac.dmg
else
    SUFFIX=$(sed -n 's/^BUILD_SUFFIX=//p' .env | tail -n 1 | tr -cd 'A-Za-z0-9._-')
    make_dmg "$PACKED" "dist/KabeCam-Mac-${SUFFIX:-rieng-co-mat-khau}.dmg"
    echo "File này có mật khẩu bên trong, chỉ dùng cho máy của bạn."
fi
