#!/bin/zsh
# Builds the app and wraps it in a .app in ./build. Its name, identifiers and version come from app.env.
# Low priority and at most BUILD_JOBS (default 2) compilers, so the build doesn't take over the Mac.
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=${1:-release}
source "${APP_ENV_FILE:-./app.env}"
JOBS="${BUILD_JOBS:-2}"
nice -n 15 swift build -c "$CONFIG" -j "$JOBS" --product MacApp
BIN_DIR="$(swift build -c "$CONFIG" -j "$JOBS" --show-bin-path)"
APP="build/$APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Licenses"
EXE="${EXECUTABLE_NAME:-$APP_NAME}"
cp "$BIN_DIR/MacApp" "$APP/Contents/MacOS/$EXE"
cp Packaging/Licenses/* "$APP/Contents/Resources/Licenses/"
mkdir -p "$APP/Contents/Resources/Dictionaries"
cp Packaging/Dictionaries/* "$APP/Contents/Resources/Dictionaries/"
# Help pages: the product name goes in where they say {{APP}}.
mkdir -p "$APP/Contents/Resources/Help"
for f in Packaging/Help/*; do
  case "$f" in
    *.html) sed -e "s/{{APP}}/$(print -r -- "$APP_NAME" | sed -e 's/[\/&]/\\&/g')/g" "$f" > "$APP/Contents/Resources/Help/${f:t}" ;;
    *) cp "$f" "$APP/Contents/Resources/Help/" ;;
  esac
done
# The icon is drawn by scripts/make-icon.swift; delete Packaging/AppIcon.icns to draw it again.
[ -f Packaging/AppIcon.icns ] || { rm -rf build/AppIcon.iconset; swift scripts/make-icon.swift build/AppIcon.iconset \
  && iconutil -c icns build/AppIcon.iconset -o Packaging/AppIcon.icns && rm -rf build/AppIcon.iconset; }
cp Packaging/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
xml() { print -r -- "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$(xml "$APP_NAME")</string>
  <key>CFBundleDisplayName</key><string>$(xml "$APP_NAME")</string>
  <key>CFBundleIdentifier</key><string>$(xml "$BUNDLE_ID")</string>
  <key>CFBundleExecutable</key><string>$(xml "$EXE")</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>$(xml "$VERSION")</string>
  <key>CFBundleVersion</key><string>$(xml "$VERSION")</string>
  <key>NSHumanReadableCopyright</key><string>$(xml "$COPYRIGHT")</string>
  <key>FeedbackEmail</key><string>$(xml "${FEEDBACK_EMAIL:-}")</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>UTImportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>com.inpage.document</string>
      <key>UTTypeDescription</key><string>InPage Document</string>
      <key>UTTypeConformsTo</key><array><string>public.data</string><string>public.content</string></array>
      <key>UTTypeTagSpecification</key>
      <dict><key>public.filename-extension</key><array><string>inp</string></array></dict>
    </dict>
    <dict>
      <key>UTTypeIdentifier</key><string>com.inpage.template</string>
      <key>UTTypeDescription</key><string>InPage Template</string>
      <key>UTTypeConformsTo</key><array><string>public.data</string><string>public.content</string></array>
      <key>UTTypeTagSpecification</key>
      <dict><key>public.filename-extension</key><array><string>int</string></array></dict>
    </dict>
    <dict>
      <key>UTTypeIdentifier</key><string>com.inpage.qps</string>
      <key>UTTypeDescription</key><string>InPage Document (QPS)</string>
      <key>UTTypeConformsTo</key><array><string>public.data</string><string>public.content</string></array>
      <key>UTTypeTagSpecification</key>
      <dict><key>public.filename-extension</key><array><string>qps</string></array></dict>
    </dict>
    <dict>
      <key>UTTypeIdentifier</key><string>com.inpage.story</string>
      <key>UTTypeDescription</key><string>InPage Story Editor File</string>
      <key>UTTypeConformsTo</key><array><string>public.data</string><string>public.content</string></array>
      <key>UTTypeTagSpecification</key>
      <dict><key>public.filename-extension</key><array><string>ins</string></array></dict>
    </dict>
  </array>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>InPage Document</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>CFBundleTypeIconSystemGenerated</key><integer>1</integer>
      <key>LSHandlerRank</key><string>Default</string>
      <key>LSItemContentTypes</key><array><string>com.inpage.document</string></array>
      <key>NSDocumentClass</key><string>InpDocument</string>
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>InPage Template</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>CFBundleTypeIconSystemGenerated</key><integer>1</integer>
      <key>LSHandlerRank</key><string>Default</string>
      <key>LSItemContentTypes</key><array><string>com.inpage.template</string></array>
      <key>NSDocumentClass</key><string>InpDocument</string>
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>InPage Document (QPS)</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>CFBundleTypeIconSystemGenerated</key><integer>1</integer>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key><array><string>com.inpage.qps</string></array>
      <key>NSDocumentClass</key><string>InpDocument</string>
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>InPage Story Editor File</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>CFBundleTypeIconSystemGenerated</key><integer>1</integer>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key><array><string>com.inpage.story</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST
# Signing: our self-signed "Grabwell Utilities" certificate when this Mac has it (the app keeps its macOS permissions
# and Keychain access across updates), otherwise ad hoc. Setup and backup: ~/.grabwell-signing/README.txt.
SIGN_DIR="${GRABWELL_SIGNING_DIR:-$HOME/.grabwell-signing}"
SIGN_KC="$HOME/Library/Keychains/grabwell-signing.keychain-db"
if [ -f "$SIGN_DIR/keychain-password.txt" ] && [ -f "$SIGN_KC" ]; then
  security unlock-keychain -p "$(cat "$SIGN_DIR/keychain-password.txt")" "$SIGN_KC"
  SIGN_ARGS=(--keychain "$SIGN_KC" --sign "Grabwell Utilities")
else
  SIGN_ARGS=(--sign -)
fi
# Local symbols and debug names (which hold build paths) are taken out of release builds before signing.
[ "$CONFIG" = release ] && strip -S -x "$APP/Contents/MacOS/$EXE"
codesign --force "${SIGN_ARGS[@]}" "$APP" >/dev/null 2>&1 || true
echo "Built $APP"
