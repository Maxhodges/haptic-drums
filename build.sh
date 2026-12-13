#!/bin/sh
# Builds ./haptic-drums, ./haptic-midi, ./haptic-sweep, ./haptic-server, ./haptic-gen and ./haptic-sing for this Mac. Run: ./build.sh && ./haptic-drums
set -e
cd "$(dirname "$0")"
arch=$(uname -m)
for name in drums midi sweep server gen sing analyze-sweep; do
  out="haptic-$name"; [ "$name" = analyze-sweep ] && out=analyze-sweep
  swiftc -O -target "$arch-apple-macos12" "$name.swift" -o "$out.new"
  codesign -s - -f "$out.new" 2>/dev/null
  mv -f "$out.new" "$out"
done
echo "built ./haptic-drums, ./haptic-midi, ./haptic-sweep, ./haptic-server, ./haptic-gen and ./haptic-sing. Mute your Mac, then run: ./haptic-drums"
