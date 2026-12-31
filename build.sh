#!/bin/bash
set -eu
cd "$(dirname "$0")"
case "${1:-release}" in
  release) flags=(-O -whole-module-optimization); out=build ;;
  debug) flags=(-Onone -g); out=build/debug ;;
  *) echo "Usage: bash build.sh [release|debug]" >&2; exit 2 ;;
esac
app="$out/Orbit.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
cp Bridge/id "$app/Resources/BridgeID"
cp LICENSE "$app/Resources/"
cp -R Resources/*.lproj "$app/Resources/"
flags+=(-swift-version 5 -target arm64-apple-macos14.2 -module-cache-path "$PWD/build/cache")
swiftc "${flags[@]}" Sources/*.swift -o "$app/MacOS/Orbit"
cp Info.plist "$app/"
swiftc "${flags[@]}" Bridge/main.swift -o "$app/MacOS/OrbitMusic"
codesign --force --sign - "$app/MacOS/OrbitMusic"
codesign --force --sign - "$out/Orbit.app"
