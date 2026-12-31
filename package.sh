#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app=build/Orbit.app
codesign --verify --deep --strict "$app"
codesign --verify --strict "$app/Contents/MacOS/OrbitMusic"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
extension=$(plutil -extract version raw Extension/manifest.json)
out=build/dist
mkdir -p "$out"
tmp=$(mktemp -d)
folder=Orbit-YouTube-Music
mkdir "$tmp/$folder"
cp Extension/{manifest.json,player.js,worker.js} LICENSE "$tmp/$folder/"
mac="Orbit-$version-macOS-arm64.zip"
chrome="$folder-$extension.zip"
ditto -c -k --norsrc --keepParent "$app" "$out/$mac"
ditto -c -k --norsrc --keepParent "$tmp/$folder" "$out/$chrome"
ditto -x -k "$out/$mac" "$tmp/check"
codesign --verify --deep --strict "$tmp/check/Orbit.app"
unzip -tq "$out/$chrome"
(cd "$out" && shasum -a 256 "$mac" "$chrome" > SHA256SUMS)
awk -v v="$version" '/^## / {show=($2==v); next} show' CHANGELOG.md > "$out/release.md"
test -s "$out/release.md"
cat >> "$out/release.md" <<END

### Install

1. Download **$mac**, extract Orbit.app and move it to Applications. Requires Apple Silicon and macOS 14.2 or later. This build is ad hoc signed and has not been notarized by Apple.
2. For YouTube Music, extract **$chrome** to a permanent folder. Choose **Connect Chrome…** in Orbit. In Chrome, open chrome://extensions/, enable Developer mode and use **Load unpacked** to select the extracted folder. Refresh YouTube Music.

[Installation guide](https://github.com/zeroche22/Orbit#install-orbit) · [MIT license](https://github.com/zeroche22/Orbit/blob/v$version/LICENSE)
END
