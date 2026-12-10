#!/bin/bash
# Build (nếu code thay đổi) rồi mở KabeCam. Bấm đúp trong Finder hoặc chạy ./run.command
set -euo pipefail
cd "$(dirname "$0")"

if [ ! -f .env ]; then
    cp .env.example .env
    chmod 600 .env
fi

BIN=build/KabeCam.app/Contents/MacOS/KabeCam
if [ ! -x "$BIN" ] || [ -n "$(find Sources Resources -type f -newer "$BIN")" ]; then
    echo "Đang build..."
    ./build.sh
fi

exec "$BIN" "$PWD/.env"
