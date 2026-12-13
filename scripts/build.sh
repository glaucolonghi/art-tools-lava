#!/bin/zsh
# Builds "LAVA Studio.app" into ./build. Requires macOS 14+ and Xcode or the Command Line Tools.
set -eu
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache"
swift build --disable-sandbox -c release
APP="$PWD/build/LAVA Studio.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/LavaStudio "$APP/Contents/MacOS/LavaStudio"
cp Resources/* "$APP/Contents/Resources/"
if [[ -f Resources/AppIcon.icns ]]; then ICON='<key>CFBundleIconFile</key><string>AppIcon</string>'; else ICON=''; fi
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>LavaStudio</string>
<key>CFBundleIdentifier</key><string>academy.lava.studio</string>
<key>CFBundleName</key><string>LAVA Studio</string>
<key>CFBundleDisplayName</key><string>LAVA Studio</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.graphics-design</string>
<key>NSHighResolutionCapable</key><true/>
$ICON
</dict></plist>
PLIST
codesign --force --sign - "$APP"
echo "Built $APP"
