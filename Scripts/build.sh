#!/bin/bash
# Build a locally signed Mac application with the Command Line Tools or Xcode.
set -euo pipefail
cd "$(dirname "$0")/.."
dest="${1:-$PWD/build}"
app="$dest/Lessen Video.app"
mkdir -p "$dest"
stage="$(mktemp -d "$dest/.build.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
bundle="$stage/Lessen Video.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
xcrun --sdk macosx swiftc -O -parse-as-library -target "$(uname -m)-apple-macosx15.0" \
    -swift-version 6 -default-isolation MainActor \
    -enable-upcoming-feature NonisolatedNonsendingByDefault \
    -module-name LessenVideo VideoOptimizer/*.swift \
    -o "$bundle/Contents/MacOS/Lessen Video"
cp VideoOptimizer/Info.plist "$bundle/Contents/"
cp -R VideoOptimizer/Shaders VideoOptimizer/Bubble.icns "$bundle/Contents/Resources/"
codesign --force --sign - --timestamp=none "$bundle"
codesign --verify --strict "$bundle"
if [[ -e "$app" ]]; then
    if [[ ! -f "$app/Contents/Info.plist" ]] || [[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" != "in.nisargkavi.lessen.video" ]]; then
        echo "A different app exists at $app" >&2
        exit 1
    fi
    mv "$app" "$stage/previous.app"
fi
mv "$bundle" "$app"
echo "$app"
