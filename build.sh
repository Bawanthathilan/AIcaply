#!/bin/bash
# ./build.sh             builds build/AIcaply.app
# ./build.sh test        runs the tests
# ./build.sh icon        redraws Resources/AppIcon.icns from the logo
# ./build.sh snapshot    draws every screen with sample data into build/screens
set -euo pipefail
cd "$(dirname "$0")"
FLAGS=(-swift-version 5 -target "$(uname -m)-apple-macos13.0")
mkdir -p build

case "${1:-app}" in
test)
    swiftc "${FLAGS[@]}" Sources/Logic.swift Tests/main.swift -o build/tests
    build/tests ;;
snapshot)
    mkdir -p build/screens
    swiftc "${FLAGS[@]}" -parse-as-library -D SNAPSHOT Sources/*.swift Tests/Snapshot.swift -o build/snapshot
    build/snapshot build/screens ;;
icon)
    rm -rf build/AppIcon.iconset
    mkdir -p build/AppIcon.iconset
    swiftc "${FLAGS[@]}" -parse-as-library Sources/Logo.swift Tools/MakeIcon.swift -o build/makeicon
    build/makeicon build/AppIcon.iconset
    iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns ;;
app)
    APP=build/AIcaply.app
    rm -rf "$APP"
    mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
    cp Resources/Info.plist "$APP/Contents/"
    cp Resources/AppIcon.icns "$APP/Contents/Resources/"
    cp LICENSE "$APP/Contents/Resources/"
    swiftc "${FLAGS[@]}" -O -parse-as-library Sources/*.swift -o "$APP/Contents/MacOS/AIcaply"
    xattr -cr "$APP"
    # Signed for this Mac only. After a rebuild macOS asks once before the new copy can read the saved cookie.
    codesign --force --sign - "$APP"
    echo "Built $APP" ;;
*) echo "Usage: ./build.sh [app|test|snapshot|icon]" >&2; exit 1 ;;
esac
