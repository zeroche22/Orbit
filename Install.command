#!/bin/bash
set -eu
cd "$(dirname "$0")"
source_app="$PWD/build/Orbit.app"
target="$HOME/Applications/Orbit.app"
codesign --verify --deep --strict "$source_app"
if pgrep -x -u "$(id -u)" Orbit >/dev/null; then
    echo "Quit Orbit from the menu bar, then run Install.command again."
    exit 1
fi
mkdir -p "$HOME/Applications"
backup=$(mktemp -d "$HOME/Applications/.Orbit-update.XXXXXX")
ditto "$source_app" "$backup/new.app"
codesign --verify --deep --strict "$backup/new.app"
if [[ -e "$target" ]]; then
    test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$target/Contents/Info.plist")" = "local.zero.OrbitIsland"
    mv "$target" "$backup/previous.app"
    echo "Previous version saved in $backup/previous.app"
fi
if ! mv "$backup/new.app" "$target"; then
    if [[ -e "$backup/previous.app" && ! -e "$target" ]]; then mv "$backup/previous.app" "$target"; fi
    exit 1
fi
open "$target"
echo "Reload Orbit for YouTube Music at chrome://extensions and refresh YouTube Music."
