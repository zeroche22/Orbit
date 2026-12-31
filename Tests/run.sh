#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
sources=()
for file in Sources/*.swift; do
    case "$file" in Sources/main.swift|Sources/Login.swift) continue ;; esac
    sources+=("$file")
done
mkdir -p build
swiftc -swift-version 5 -target arm64-apple-macos14.2 -module-cache-path "$PWD/build/cache" "${sources[@]}" Tests/main.swift -o build/OrbitTests
build/OrbitTests --check
node Tests/transport.js
node --check Extension/worker.js
python3 Tests/localization.py
