#!/bin/sh
# Builds build/minispot.app from the Swift package, signed for this Mac only.
# The version comes from MINISPOT_VERSION when set (the release workflow passes it), otherwise from the
# latest vX.Y.Z tag: a build three commits after v0.1.0 shows 0.1.0-3-gabc1234.
set -eu
cd "$(dirname "$0")/.."
version=${MINISPOT_VERSION:-$(git describe --tags --match 'v[0-9]*' 2>/dev/null | sed 's/^v//' || true)}
version=${version:-0.0.0-dev}
swift build -c release --product Minispot
app=build/minispot.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Minispot" "$app/Contents/MacOS/minispot"
cp Resources/Info.plist "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" "$app/Contents/Info.plist"
# The Icon Composer icon becomes Assets.car (macOS 26) plus AppIcon.icns for older systems; needs Xcode 26.
# actool resolves relative paths against another directory than ours, and can exit 0 having produced nothing.
log=$(xcrun actool "$PWD/Resources/AppIcon.icon" --compile "$PWD/$app/Contents/Resources" --app-icon AppIcon \
    --platform macosx --minimum-deployment-target 14.0 --output-partial-info-plist /dev/null 2>&1) &&
    [ -s "$app/Contents/Resources/Assets.car" ] && [ -s "$app/Contents/Resources/AppIcon.icns" ] || {
    printf '%s\nactool did not build the app icon\n' "$log" >&2
    exit 1
}
codesign --force --sign - "$app"
echo "$app ($version)"
