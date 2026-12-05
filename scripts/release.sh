#!/bin/zsh
# Publishes a GitHub release with Snowfall.dmg attached.
# Usage: scripts/release.sh 1.0.1 "What changed"
# Needs the GitHub CLI (gh) logged in. The DMG keeps the same file name on every release, so
#   https://github.com/<user>/snowfall/releases/latest/download/Snowfall.dmg
# always downloads the newest version.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?usage: scripts/release.sh <version> [notes]}"
NOTES="${2:-Snowfall $VERSION}"

# Stamp the version into Info.plist (committed, so the repo matches the release).
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" Resources/Info.plist
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $VERSION" Resources/Info.plist

./scripts/make-dmg.sh

git add -A
git diff --cached --quiet || git commit -m "Release v$VERSION"
git push

gh release create "v$VERSION" build/Snowfall.dmg --title "Snowfall $VERSION" --notes "$NOTES"
echo "Download: $(gh repo view --json url -q .url)/releases/latest/download/Snowfall.dmg"
