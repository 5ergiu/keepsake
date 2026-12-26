#!/bin/zsh
set -euo pipefail
umask 077
cd "${0:A:h}"
app="$PWD/.build/Keepsake.app"
bin="$app/Contents/MacOS"
mkdir -p "$bin" "$app/Contents/Resources" .build/Keepsake.iconset
cargo build --locked --release
cp target/release/keepsake "$bin/Engine"
cp Native/Info.plist "$app/Contents/"
swift Native/Icon.swift
iconutil -c icns .build/Keepsake.iconset -o "$app/Contents/Resources/Keepsake.icns"
swiftc -parse-as-library -swift-version 6 -O Native/Analyze.swift -o "$bin/Analyze"
swiftc -swift-version 6 -O Native/{App,Library,Design}.swift -o "$bin/Keepsake"
for file in "$bin/Analyze" "$bin/Engine" "$app"; do
 codesign --force -s "${SIGN_IDENTITY:--}" --timestamp=none "$file"
done
codesign --verify --deep --strict "$app"
if [[ "${1:-}" == --install ]]; then
 dest="$HOME/Applications/Keepsake.app"
 if [[ -e "$dest" ]]; then
  [[ "$(plutil -extract CFBundleIdentifier raw "$dest/Contents/Info.plist")" == local.keepsake.photos ]] || exit 1
  ! pgrep -x Keepsake >/dev/null || { echo "Quit Keepsake before installing."; exit 1; }
  mv "$dest" "$HOME/Applications/Keepsake-previous-$(date +%s).app-backup"
 fi
 ditto "$app" "$dest"
 codesign --verify --deep --strict "$dest"
fi
