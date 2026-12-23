#!/bin/sh
set -eu
name=Tungku
from=${INSTALL_FROM:-https://github.com/toselab/tungku/releases/latest/download/$name.zip}
to=${INSTALL_TO:-/Applications}
[ "$(uname -sm)" = "Darwin arm64" ] || { echo "$name needs a Mac with Apple silicon."; exit 1; }
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ] || { echo "$name needs macOS 26 or later."; exit 1; }
[ -w "$to" ] || to=$HOME/Applications
if pgrep -qf "^$to/$name.app/Contents/MacOS/"; then
  echo "Quit $name first, then run this again."
  exit 1
fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
echo "Downloading $name..."
curl -fL --progress-bar -o "$work/$name.zip" "$from"
ditto -x -k "$work/$name.zip" "$work"
codesign --verify --deep --strict "$work/$name.app" || { echo "The download is damaged. Nothing was installed."; exit 1; }
mkdir -p "$to"
rm -rf "$to/$name.app"
mv "$work/$name.app" "$to/"
open "$to/$name.app"
echo "$name is in $to."
