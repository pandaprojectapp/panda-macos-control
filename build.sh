#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
if [ -z "${SDKROOT:-}" ] && [ "$(xcode-select -p 2>/dev/null || true)" = "/Library/Developer/CommandLineTools" ]; then
  plugins=(/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/*SwiftUIMacros*(N))
  core_iface="/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk/System/Library/Frameworks/SwiftUICore.framework/Modules/SwiftUICore.swiftmodule/arm64e-apple-macos.swiftinterface"
  if [ ${#plugins[@]} -eq 0 ] && [ -f "$core_iface" ] && grep -q "StateMacro" "$core_iface"; then
    fallback_sdk=(/Library/Developer/CommandLineTools/SDKs/MacOSX26.*.sdk(NOn))
    if [ ${#fallback_sdk[@]} -gt 0 ]; then
      export SDKROOT="${fallback_sdk[1]}"
      echo "Используется совместимый SDK без StateMacro: $SDKROOT"
    fi
  fi
fi
# Universal build: one app for Intel and Apple Silicon (each slice keeps its own model checks, see #if arch).
swift build -c release --arch x86_64
swift build -c release --arch arm64
APP="PandaMacOSControl.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create .build/x86_64-apple-macosx/release/PandaFanControl .build/arm64-apple-macosx/release/PandaFanControl -output "$APP/Contents/MacOS/PandaFanControl"
mkdir -p "$APP/Contents/Library/PrivilegedHelperTools"
clang -arch x86_64 -arch arm64 -mmacosx-version-min=13.0 -I Sources/SMCReader/include -I Sources/Helper -Wall -Wextra -Werror Sources/Helper/main.c Sources/SMCReader/SMCReader.c -framework IOKit -o "$APP/Contents/Library/PrivilegedHelperTools/local.pandafancontrol.helper"
codesign -s - --force "$APP/Contents/MacOS/PandaFanControl"
codesign -s - --force "$APP/Contents/Library/PrivilegedHelperTools/local.pandafancontrol.helper"
cp helper.plist "$APP/Contents/Resources/local.pandafancontrol.helper.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>PandaFanControl</string>
  <key>CFBundleIdentifier</key><string>local.pandafancontrol</string>
  <key>CFBundleName</key><string>Panda MacOS Control</string>
  <key>CFBundleDisplayName</key><string>Panda MacOS Control</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>1.3.0</string>
  <key>CFBundleVersion</key><string>8</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>local.pandafancontrol</string><key>CFBundleURLSchemes</key><array><string>pandacontrol</string></array></dict></array>
  <key>NSHumanReadableCopyright</key><string>© 2026 Panda Project. MIT License.</string>
</dict></plist>
PLIST
codesign -s - --force "$APP"
printf 'Готово: %s/%s\n' "$PWD" "$APP"
