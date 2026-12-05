#!/bin/zsh
# Builds Snowfall and installs it into /Applications, then launches it.
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build-app.sh

pkill -x Snowfall 2>/dev/null || true
rm -rf /Applications/Snowfall.app
cp -R build/Snowfall.app /Applications/
echo "Installed /Applications/Snowfall.app"
open /Applications/Snowfall.app
