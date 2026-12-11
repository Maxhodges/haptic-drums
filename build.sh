#!/bin/sh
# Builds ./trackpad-drums for this Mac. Run: ./build.sh && ./trackpad-drums
set -e
cd "$(dirname "$0")"
arch=$(uname -m)
swiftc -O -target "$arch-apple-macos12" drums.swift -o trackpad-drums.new
codesign -s - -f trackpad-drums.new 2>/dev/null
mv -f trackpad-drums.new trackpad-drums
echo "built ./trackpad-drums. Mute your Mac, then run: ./trackpad-drums"
