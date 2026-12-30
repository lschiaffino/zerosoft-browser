#!/bin/sh
# Builds ZeroBrowser and wraps it in dist/ZeroBrowser.app, ad-hoc signed,
# plus dist/ZeroBrowser-mac.zip ready to upload to a release.
#
#   scripts/package-app.sh [version]        # e.g. 0.1.0-preview.1 (default: latest tag or 0.0.0)
#   CONFIG=debug scripts/package-app.sh     # faster local check (default: release)
#   BUILD_NUMBER=42 scripts/package-app.sh  # CFBundleVersion (default: 1)
#
# Not Developer ID signed and not notarized: the first time, open it with
# right-click > Open, or run `xattr -dr com.apple.quarantine ZeroBrowser.app`.
set -eu
cd "$(dirname "$0")/.."

VERSION=${1:-$(git describe --tags --abbrev=0 2>/dev/null || echo 0.0.0)}
VERSION=${VERSION#v}
SHORT_VERSION=$(echo "$VERSION" | sed -E 's/^([0-9]+(\.[0-9]+){0,2}).*/\1/')
CONFIG=${CONFIG:-release}
BUILD_NUMBER=${BUILD_NUMBER:-1}
BUNDLE_ID=ai.zerosoft.browser

swift build -c "$CONFIG" --product ZeroBrowser
BIN=$(swift build -c "$CONFIG" --show-bin-path)

APP=dist/ZeroBrowser.app
rm -rf "$APP" dist/ZeroBrowser-mac.zip
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/ZeroBrowser" "$APP/Contents/MacOS/ZeroBrowser"

# Resources go flat into Contents/Resources (see AppResources.swift); the
# SwiftPM resource bundle can't sit at the app root, codesign rejects it.
cp Sources/ZeroBrowser/Resources/blocklist.json \
   Sources/ZeroBrowser/Resources/snapshot.js \
   Sources/ZeroBrowser/Resources/find.js \
   Sources/ZeroBrowser/Resources/visible.js \
   Sources/ZeroBrowser/Resources/reader.js \
   Sources/ZeroBrowser/Resources/easyprivacy.txt \
   Sources/ZeroBrowser/Resources/easylist.txt "$APP/Contents/Resources/"

PLIST="$APP/Contents/Info.plist"
cp Sources/ZeroBrowser/Info.plist "$PLIST"   # keeps the camera/microphone usage strings
pb() { /usr/libexec/PlistBuddy -c "$1" "$PLIST"; }
pb "Add :CFBundleIdentifier string $BUNDLE_ID"
pb "Add :CFBundleDisplayName string ZeroBrowser"
pb "Add :CFBundleExecutable string ZeroBrowser"
pb "Add :CFBundlePackageType string APPL"
pb "Add :CFBundleInfoDictionaryVersion string 6.0"
pb "Add :CFBundleShortVersionString string $SHORT_VERSION"
pb "Add :CFBundleVersion string $BUILD_NUMBER"
pb "Add :ZSFullVersion string $VERSION"
pb "Add :LSMinimumSystemVersion string 14.0"
pb "Add :LSApplicationCategoryType string public.app-category.productivity"
pb "Add :NSHighResolutionCapable bool true"
pb "Add :NSPrincipalClass string NSApplication"
if [ -f Resources/AppIcon.icns ]; then
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
  pb "Add :CFBundleIconFile string AppIcon"
fi
plutil -lint "$PLIST"
printf 'APPL????' > "$APP/Contents/PkgInfo"

codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict --verbose=2 "$APP"

ditto -c -k --keepParent "$APP" dist/ZeroBrowser-mac.zip
echo "Packaged $APP ($VERSION, build $BUILD_NUMBER) and dist/ZeroBrowser-mac.zip"
