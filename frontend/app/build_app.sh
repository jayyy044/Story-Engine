#!/bin/bash
# Builds "afterimg.app" into frontend/dist/. With --install, also puts it in /Applications (any old copy, including one
# named "Afterimg.app", goes to the Trash first: the disk is case-insensitive, so copying over it would keep the old name).
# The icon, the conveyor's baked ASCII and the fonts are static files in Resources/ (no Python at build time). To re-bake
# the conveyor after changing its cards: python3 tools/bake_card.py tools Resources/Fonts/DepartureMono-Regular.otf Resources/Conveyor
# The app carries its own copy of the engine (backend/build/release/story) and of ONNX Runtime
# (Contents/Frameworks, from backend/third_party/). The engine still reads the model from
# backend/models/, so this app is for this Mac, with this repo in place.
set -euo pipefail
cd "$(dirname "$0")"
REPO="$(cd ../.. && pwd)"
APP_NAME="afterimg"
DIST="$REPO/frontend/dist"
APP="$DIST/$APP_NAME.app"

echo "== engine (backend, release)"
(cd "$REPO/backend" && cmake --preset release >/dev/null && cmake --build --preset release)

echo "== app (swift, release)"
swift build -c release
BIN="$(swift build -c release --show-bin-path)/StoryEngine"

echo "== bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Fonts"
cp "$BIN" "$APP/Contents/MacOS/StoryEngine"
strip -Sx "$APP/Contents/MacOS/StoryEngine"
cp "$REPO/backend/build/release/story" "$APP/Contents/MacOS/story"
# ONNX Runtime goes inside the app; the engine finds it through @rpath (the library's install name is
# @rpath/libonnxruntime.1.dylib). The build's own rpath (into backend/third_party) is removed so the app
# never quietly loads the repo's copy instead.
mkdir -p "$APP/Contents/Frameworks"
cp "$REPO/backend/third_party/onnxruntime-osx-arm64-1.32.0/lib/libonnxruntime.1.32.0.dylib" "$APP/Contents/Frameworks/libonnxruntime.1.dylib"
for rp in $(otool -l "$APP/Contents/MacOS/story" | awk '/LC_RPATH/{getline; getline; print $2}'); do
  install_name_tool -delete_rpath "$rp" "$APP/Contents/MacOS/story"
done
install_name_tool -add_rpath @executable_path/../Frameworks "$APP/Contents/MacOS/story"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp -R Resources/Conveyor "$APP/Contents/Resources/Conveyor"
# Fonts (SIL OFL 1.1; each licence ships beside its font). Registered by ATSApplicationFontsPath: no launch code.
cp Resources/Fonts/* "$APP/Contents/Resources/Fonts/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>local.afterimg</string>
  <key>CFBundleExecutable</key><string>StoryEngine</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.photography</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>ATSApplicationFontsPath</key><string>Fonts</string>
</dict>
</plist>
PLIST
# Ad-hoc signature (no Apple account needed); sign the library and the engine first, then the app.
codesign --force -s - "$APP/Contents/Frameworks/libonnxruntime.1.dylib"
codesign --force -s - "$APP/Contents/MacOS/story"
codesign --force -s - "$APP"
echo "built $APP"

if [[ "${1:-}" == "--install" ]]; then
  for old in /Applications/Afterimg.app "/Applications/$APP_NAME.app"; do   # one path on this disk; both spellings for safety
    if [[ -e "$old" ]]; then trash -s "$old"; echo "moved the old copy in /Applications to the Trash"; fi
  done
  cp -R "$APP" /Applications/
  echo "installed /Applications/$APP_NAME.app"
fi
