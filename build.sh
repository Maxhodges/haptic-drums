#!/bin/sh
# Builds ./haptic-drums for this Mac. Run: ./build.sh && ./haptic-drums
set -e
cd "$(dirname "$0")"
arch=$(uname -m)
swiftc -O -target "$arch-apple-macos12" drums.swift -o haptic-drums.new
codesign -s - -f haptic-drums.new 2>/dev/null
mv -f haptic-drums.new haptic-drums
echo "built ./haptic-drums. Mute your Mac, then run: ./haptic-drums"
