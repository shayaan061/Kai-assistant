#!/bin/sh
set -eu

cd "$(dirname "$0")"
./build-app.sh --arch arm64 --arch x86_64

stage=$(mktemp -d "dist/.build-dmg.XXXXXX")
trap 'rm -rf "$stage"' EXIT
trap 'exit 1' HUP INT TERM

mkdir "$stage/volume"
ditto dist/Kai.app "$stage/volume/Kai.app"
ln -s /Applications "$stage/volume/Applications"

hdiutil create -srcfolder "$stage/volume" -volname Kai -fs HFS+ -format UDZO "$stage/Kai.dmg"
hdiutil verify "$stage/Kai.dmg"
mv -f "$stage/Kai.dmg" dist/Kai.dmg
printf 'Built %s/dist/Kai.dmg\n' "$PWD"
