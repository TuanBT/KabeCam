#!/bin/bash
# Build app cho Android TV (FPT Play Box, Chromecast có Google TV...).
#   ./build-tv.sh             bản công khai, có màn đăng nhập  -> dist/KabeCam-TV.apk
#   ./build-tv.sh --private   gắn sẵn tài khoản trong .env     -> dist/KabeCam-TV-<BUILD_SUFFIX trong .env>.apk
set -euo pipefail
cd "$(dirname "$0")"
export JAVA_HOME=${JAVA_HOME:-/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home}
export ANDROID_HOME=${ANDROID_HOME:-/opt/homebrew/share/android-commandlinetools}

# Khoá ký app, tạo một lần và nằm ngoài repo. Mất khoá thì người dùng không cập nhật được.
KEYS="$HOME/.kabecam"
if [ ! -f "$KEYS/keystore.properties" ]; then
    mkdir -p "$KEYS"
    chmod 700 "$KEYS"
    PASSWORD=$(openssl rand -hex 16)
    "$JAVA_HOME/bin/keytool" -genkeypair -keystore "$KEYS/release.keystore" -alias kabecam \
        -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=KabeCam" \
        -storepass "$PASSWORD" -keypass "$PASSWORD"
    printf 'storeFile=%s\npassword=%s\n' "$KEYS/release.keystore" "$PASSWORD" > "$KEYS/keystore.properties"
    chmod 600 "$KEYS"/*
    echo "Đã tạo khoá ký app trong $KEYS. Hãy sao lưu thư mục này."
fi

OUT=dist/KabeCam-TV.apk
ARGS=(clean assembleRelease --no-daemon -q)
if [ "${1:-}" = "--private" ]; then
    [ -f .env ] || { echo "Chưa có .env"; exit 1; }
    ACCOUNT=$(mktemp -d)
    # Dọn cả thư mục build để mật khẩu không sót lại cho lần build công khai sau.
    trap 'rm -rf "$ACCOUNT" android-tv/app/build' EXIT
    cp .env "$ACCOUNT/account.env"
    ARGS+=("-PaccountDir=$ACCOUNT")
    SUFFIX=$(sed -n 's/^BUILD_SUFFIX=//p' .env | tail -n 1 | tr -cd 'A-Za-z0-9._-')
    SUFFIX=${SUFFIX:-rieng-co-mat-khau}
    OUT=dist/KabeCam-TV-$SUFFIX.apk
fi

gradle -p android-tv "${ARGS[@]}"
mkdir -p dist
cp android-tv/app/build/outputs/apk/release/app-release.apk "$OUT"
echo "Xong: $PWD/$OUT"
