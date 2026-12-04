#!/bin/zsh
# Builds build/LockWatch.app (universal: Apple Silicon + Intel, ad-hoc signed).
# Needs only the Command Line Tools:  xcode-select --install
set -e
cd "$(dirname "$0")"
APP=build/LockWatch.app
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/obj
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

for ARCH in arm64 x86_64; do
  echo "Compiling $ARCH…"
  swiftc -O -swift-version 5 -parse-as-library -target $ARCH-apple-macos13.0 \
    -framework AppKit -framework SwiftUI -framework AVFoundation -framework CoreLocation \
    -framework IOKit -framework ServiceManagement \
    Sources/*.swift -o build/obj/LockWatch-$ARCH
done
lipo -create build/obj/LockWatch-arm64 build/obj/LockWatch-x86_64 -output "$APP/Contents/MacOS/LockWatch"
rm -rf build/obj
codesign --force --sign - --identifier io.github.mouftz.LockWatch "$APP"
echo "Built $APP"
