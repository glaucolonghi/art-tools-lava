#!/bin/zsh
# Rebuilds Resources/AppIcon.icns from Brand/longhi-academy-mark.svg.
set -eu
cd "$(dirname "$0")/.."
SET="$(mktemp -d)/AppIcon.iconset"
swift scripts/make-icon.swift "$PWD" "$SET"
iconutil -c icns "$SET" -o Resources/AppIcon.icns
echo "Wrote Resources/AppIcon.icns"
