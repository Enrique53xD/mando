#!/bin/sh
# Builds and installs Mando in /Applications and opens the Mac app.
# To use it without building, download the DMG from https://github.com/Enrique53xD/mando/releases/latest
set -e
cd "$(dirname "$0")"
command -v xcodegen >/dev/null || brew install xcodegen
xcodegen
xcodebuild -project Mando.xcodeproj -scheme MacRemote -configuration Release -destination 'platform=macOS' -derivedDataPath build build
osascript -e 'quit app "Mando"' 2>/dev/null || true
rm -rf /Applications/Mando.app
cp -R build/Build/Products/Release/Mando.app /Applications/
open /Applications/Mando.app
echo "Done. For the iPhone, open Mando.xcodeproj and run the MacRemoteiOS scheme."
