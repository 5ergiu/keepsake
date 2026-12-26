#!/bin/zsh
set -euo pipefail
umask 077
cd "${0:A:h}"
if (( $# > 1 )) || [[ -n "${1:-}" && "$1" != --install ]]; then
  print -ru2 "Usage: ./build.sh [--install]"
  exit 64
fi

app="$PWD/.build/Keepsake.app"
bin="$app/Contents/MacOS"
mkdir -p "$bin" "$app/Contents/Resources" .build/Keepsake.iconset

cargo build --locked --release --target-dir target
cp target/release/keepsake "$bin/Engine"
cp macOS/Resources/Info.plist "$app/Contents/"
plutil -lint "$app/Contents/Info.plist"
swift scripts/Icon.swift
iconutil -c icns .build/Keepsake.iconset -o "$app/Contents/Resources/Keepsake.icns"

swiftc -parse-as-library -swift-version 6 -O macOS/Analysis/*.swift -o "$bin/Analyze"
swiftc -swift-version 6 -O macOS/{App,Core}/*.swift -o "$bin/Keepsake"
for file in "$bin/Analyze" "$bin/Engine" "$app"; do
  codesign --force -s "${SIGN_IDENTITY:--}" --timestamp=none "$file"
done
codesign --verify --deep --strict "$app"
print "Built $app"

if [[ "${1:-}" == --install ]]; then
  scripts/install.sh "$app"
fi
