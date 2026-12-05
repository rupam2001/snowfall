#!/bin/zsh
# Builds build/Snowfall.app and packs it into build/Snowfall.dmg (drag-to-Applications installer).
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build-app.sh

STAGE=build/dmg
rm -rf "$STAGE" build/Snowfall.dmg
mkdir -p "$STAGE"
cp -R build/Snowfall.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"

hdiutil create -volname "Snowfall" -srcfolder "$STAGE" -ov -format UDZO -fs HFS+ build/Snowfall.dmg >/dev/null
rm -rf "$STAGE"
echo "Created build/Snowfall.dmg ($(du -h build/Snowfall.dmg | cut -f1))"
