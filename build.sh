#!/bin/zsh
# Builds, signs and installs MiNode into /Applications.
set -e
cd "$(dirname "$0")"
APP=build/MiNode.app
rm -rf build && mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
swiftc -swift-version 5 -O -target arm64-apple-macos14.0 Sources/*.swift -o $APP/Contents/MacOS/MiNode
cp Info.plist $APP/Contents/
[ -f AppIcon.icns ] && cp AppIcon.icns $APP/Contents/Resources/
# Sign with a stable identity so macOS treats each rebuild as the same app
# (keeps the launch-at-login registration across rebuilds).
codesign --force --options runtime --sign "${SIGN_ID:-A514F3CAAF91740B7C7762FBC849A929D5AA86FA}" $APP
pkill -x MiNode 2>/dev/null || true
rm -rf /Applications/MiNode.app && ditto $APP /Applications/MiNode.app
echo "Instalado en /Applications/MiNode.app"
