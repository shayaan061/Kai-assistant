#!/bin/sh
set -eu

cd "$(dirname "$0")"
swift build -c release --disable-sandbox "$@"
binary_dir=$(swift build -c release --disable-sandbox "$@" --show-bin-path)

mkdir -p dist
stage=$(mktemp -d "dist/.build-app.XXXXXX")
trap 'rm -rf "$stage"' EXIT HUP INT TERM

app="$stage/Kai.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary_dir/Kai" "$app/Contents/MacOS/Kai"
cp Info.plist "$app/Contents/Info.plist"

iconset="$stage/Kai.iconset"
mkdir "$iconset"
swift AppIcon.swift "$iconset/icon_512x512@2x.png"
sips -z 256 256 "$iconset/icon_512x512@2x.png" \
    --out "$app/Contents/Resources/KaiMark.png" >/dev/null
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$iconset/icon_512x512@2x.png" \
        --out "$iconset/icon_${size}x${size}.png" >/dev/null
    if [ "$size" -lt 512 ]; then
        double=$((size * 2))
        sips -z "$double" "$double" "$iconset/icon_512x512@2x.png" \
            --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
    fi
done
iconutil --convert icns --output "$app/Contents/Resources/Kai.icns" "$iconset"

codesign --force --sign - "$app"
codesign --verify --strict "$app"
if [ -e dist/Kai.app ]; then
    mv dist/Kai.app "$stage/Previous.app"
fi
if ! mv "$app" dist/Kai.app; then
    if [ -e "$stage/Previous.app" ]; then mv "$stage/Previous.app" dist/Kai.app; fi
    exit 1
fi
printf 'Built %s/dist/Kai.app\n' "$PWD"
