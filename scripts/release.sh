#!/bin/bash
# Publish a Brew Man release to GitHub.
#   scripts/release.sh 0.2.0
# Builds the release app with that version, zips it, writes a SHA-256 checksum, and creates
# the GitHub release `v0.2.0` with both files. The notes are the commit subjects since the
# previous release. Installed copies of the app find the release and offer to update.
set -euo pipefail

VERSION="${1:-}"
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "usage: scripts/release.sh MAJOR.MINOR.PATCH   (for example 0.2.0)" >&2
    exit 1
fi
TAG="v$VERSION"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if [[ -n "$(git status --porcelain)" ]]; then
    echo "The working tree has uncommitted changes. Commit them first." >&2
    exit 1
fi
if git rev-parse "$TAG" >/dev/null 2>&1 || gh release view "$TAG" >/dev/null 2>&1; then
    echo "$TAG already exists." >&2
    exit 1
fi

swift test
BREWMAN_VERSION="$VERSION" scripts/bundle.sh

mkdir -p dist
ZIP="dist/BrewMan-$VERSION.zip"
rm -f "$ZIP" "$ZIP.sha256"
ditto -c -k --keepParent build/BrewMan.app "$ZIP"
(cd dist && shasum -a 256 "BrewMan-$VERSION.zip" > "BrewMan-$VERSION.zip.sha256")

PREVIOUS="$(git describe --tags --abbrev=0 2>/dev/null || true)"
NOTES="dist/notes-$VERSION.md"
if [[ -n "$PREVIOUS" ]]; then
    git log --format='- %s' "$PREVIOUS..HEAD" > "$NOTES"
else
    git log --format='- %s' > "$NOTES"
fi

git push origin HEAD
gh release create "$TAG" "$ZIP" "$ZIP.sha256" \
    --target "$(git rev-parse HEAD)" \
    --title "Brew Man $VERSION" \
    --notes-file "$NOTES"
echo "Released $TAG"
