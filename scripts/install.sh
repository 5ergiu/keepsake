#!/bin/zsh
# Stage the whole signed bundle on the destination volume before replacing anything.
set -euo pipefail
umask 077
source_app="${1:?Expected a signed Keepsake bundle}"
folder="$HOME/Applications"
dest="$folder/Keepsake.app"
id=local.keepsake.photos

validate_bundle() {
  local bundle="$1"
  [[ ! -L "$bundle" && "$(plutil -extract CFBundleIdentifier raw "$bundle/Contents/Info.plist")" == "$id" ]] || {
    print -ru2 "Refusing unexpected application path or bundle identifier in $bundle"
    return 1
  }
  codesign --verify --deep --strict "$bundle"
  for exe in Keepsake Engine Analyze; do
    [[ -x "$bundle/Contents/MacOS/$exe" ]] || return 1
  done
}

validate_bundle "$source_app"
mkdir -p "$folder"
if [[ -e "$dest" || -L "$dest" ]]; then
  validate_bundle "$dest"
  if pgrep -x Keepsake >/dev/null; then
    print -ru2 "Quit Keepsake before installing."
    exit 1
  fi
fi
stage=$(mktemp -d "$folder/.keepsake-install.XXXXXXXX")
ditto "$source_app" "$stage/Keepsake.app"
validate_bundle "$stage/Keepsake.app"
backup="$folder/Keepsake-previous-${stage:e}.app-backup"
if [[ -d "$dest" ]]; then
  mv "$dest" "$backup"
fi
if ! mv "$stage/Keepsake.app" "$dest"; then
  if [[ -d "$backup" && ! -e "$dest" ]]; then
    mv "$backup" "$dest"
  fi
  exit 1
fi
rmdir "$stage"
print "Installed $dest"
if [[ -d "$backup" ]]; then
  print "Previous version saved at $backup"
fi
