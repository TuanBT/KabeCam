#!/bin/bash
# Build một ffmpeg nhỏ để gắn vào app, chỉ gồm những gì KabeCam dùng (RTSP, H.264/H.265 -> JPEG).
# Không dùng thư viện ngoài nên máy khác không cần cài Homebrew. Kết quả: vendor/ffmpeg
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=9.0.3
SHA256=ca9648b3add91f598ae8fecdddc18d8e58adc210efff22fd14a3ed39664aa7da
SOURCE=$PWD/vendor/ffmpeg-$VERSION.tar.xz
OUT=$PWD/vendor/ffmpeg

mkdir -p vendor
[ -f "$SOURCE" ] || curl -fL --retry 5 --retry-all-errors -o "$SOURCE" "https://ffmpeg.org/releases/ffmpeg-$VERSION.tar.xz"
echo "$SHA256  $SOURCE" | shasum -a 256 -c -

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/build"
tar -xJf "$SOURCE" -C "$WORK"
cd "$WORK/build"
"../ffmpeg-$VERSION/configure" \
    --disable-everything --disable-autodetect --disable-doc --disable-debug \
    --disable-ffplay --disable-ffprobe --disable-avdevice \
    --enable-protocol=file,pipe,tcp,udp,rtp \
    --enable-demuxer=rtsp,rtp,sdp,h264,hevc \
    --enable-parser=h264,hevc \
    --enable-decoder=h264,hevc \
    --enable-encoder=mjpeg \
    --enable-muxer=image2pipe \
    --enable-filter=scale,fps,setpts,format \
    --extra-cflags=-mmacosx-version-min=12.0 \
    --extra-ldflags=-mmacosx-version-min=12.0 > configure.txt
make -s -j"$(sysctl -n hw.ncpu)" ffmpeg
strip ffmpeg
cp ffmpeg "$OUT"
echo "Xong: $OUT"
