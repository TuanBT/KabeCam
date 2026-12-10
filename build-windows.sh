#!/bin/bash
# Đóng gói bản Windows vào dist/.
#   ./build-windows.sh            gắn sẵn tài khoản trong .env       -> dist/KabeCam-Windows-<BUILD_SUFFIX trong .env>.zip
#   ./build-windows.sh --public   .env để trống, người dùng tự điền  -> dist/KabeCam-Windows.zip
# Bản gắn sẵn tài khoản chứa mật khẩu: không đưa lên GitHub, không gửi cho người khác.
set -euo pipefail
cd "$(dirname "$0")"

VERSION=v1.10.0
SHA256=59a5db8a77f6c364ec0ff604d42d3bc39455d7bdde344569753d62750bd20a8b
GO2RTC=vendor/go2rtc_win64-$VERSION.zip

if [ "${1:-}" = "--public" ]; then
    ACCOUNT=.env.example
    NAME=KabeCam-Windows
else
    ACCOUNT=.env
    [ -f .env ] || { echo "Chưa có .env. Chạy ./run.command và đăng nhập một lần trước."; exit 1; }
    SUFFIX=$(sed -n 's/^BUILD_SUFFIX=//p' .env | tail -n 1 | tr -cd 'A-Za-z0-9._-')
    NAME=KabeCam-Windows-${SUFFIX:-rieng-co-mat-khau}
fi

mkdir -p vendor
[ -f "$GO2RTC" ] || curl -fL -o "$GO2RTC" "https://github.com/AlexxIT/go2rtc/releases/download/$VERSION/go2rtc_win64.zip"
echo "$SHA256  $GO2RTC" | shasum -a 256 -c -

OUT=dist/$NAME
rm -rf "$OUT" "$OUT.zip"
mkdir -p "$OUT"
(cd windows && GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -ldflags "-s -w" -o "../$OUT/KabeCam.exe" .)
unzip -p "$GO2RTC" go2rtc_windows_amd64.exe > "$OUT/go2rtc.exe"
cp "$ACCOUNT" "$OUT/.env"
cp windows/go2rtc-LICENSE.txt "$OUT/"
(cd dist && zip -qr "$NAME.zip" "$NAME")

echo "Xong: $PWD/$OUT.zip"
[ "$ACCOUNT" = .env ] && echo "File này có mật khẩu bên trong, chỉ dùng cho máy của bạn." \
    || echo "Bản công khai: người dùng tự điền SN và mật khẩu vào file .env."
