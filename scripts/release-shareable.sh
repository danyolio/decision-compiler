#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="DecisionCompiler"
APP_VERSION="${APP_VERSION:-1.0.0}"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
ZIP_PATH="$DIST_DIR/${APP_NAME}.zip"
DMG_PATH="$DIST_DIR/${APP_NAME}.dmg"

ALLOW_DEV_SIGN=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --allow-dev-sign)
      ALLOW_DEV_SIGN=true
      shift
      ;;
    -h|--help)
      cat <<'EOF'
Usage: ./scripts/release-shareable.sh [--allow-dev-sign]

Builds a clean, API-key-free Universal macOS release of DecisionCompiler.app,
signs it with your Developer ID Application certificate, packages .zip and .dmg
in dist/, and optionally notarizes + staples when NOTARY_PROFILE is set.

Options:
  --allow-dev-sign   Allow falling back to an "Apple Development" certificate
                     for testing (note: other Macs will still see Gatekeeper).

Environment Variables:
  APP_VERSION        Bundle short version string (default: 1.0.0).
  CODESIGN_IDENTITY  Override auto-detected Keychain signing identity.
  NOTARY_PROFILE     Keychain notarytool profile name (xcrun notarytool submit).
EOF
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

SIGN_IDENTITY="${CODESIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application:/ { print $2; exit }')"
fi

if [[ -z "$SIGN_IDENTITY" ]]; then
  if [[ "$ALLOW_DEV_SIGN" == true ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development:/ { print $2; exit }')"
  fi

  if [[ -z "$SIGN_IDENTITY" || "$ALLOW_DEV_SIGN" == false ]]; then
    cat <<'EOF'
No "Developer ID Application" signing certificate was found in your Keychain.

An "Apple Development" cert only works for local builds on your own Mac.
To distribute cleanly to another Mac without Gatekeeper blocks:
  1. Open Xcode -> Settings -> Accounts -> select your Apple ID -> Manage Certificates...
  2. Click "+" -> "Developer ID Application" (requires a paid Apple Developer Program account).
  3. Re-run: ./scripts/release-shareable.sh

To build a clean key-free bundle using your local Apple Development cert anyway:
  ./scripts/release-shareable.sh --allow-dev-sign
EOF
    exit 1
  fi

  echo "Warning: Using '$SIGN_IDENTITY' (--allow-dev-sign). Other Macs will see Gatekeeper without Developer ID + notarization."
fi

STAGE_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "$STAGE_DIR"
}
trap cleanup EXIT

echo "Staging clean key-free source tree..."
cp "$ROOT_DIR/Package.swift" "$STAGE_DIR/Package.swift"
cp -R "$ROOT_DIR/Sources" "$STAGE_DIR/Sources"
cp -R "$ROOT_DIR/Tests" "$STAGE_DIR/Tests"
# Replace any local gitignored Config.swift in the staging copy with the clean example template.
cp "$ROOT_DIR/Sources/DecisionCompiler/Config.swift.example" "$STAGE_DIR/Sources/DecisionCompiler/Config.swift"

echo "Building Universal macOS release binary (arm64 + x86_64)..."
cd "$STAGE_DIR"
if swift build -c release --arch arm64 --arch x86_64; then
  BIN_PATH="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/${APP_NAME}"
else
  echo "Universal build failed; falling back to host architecture release build..."
  swift build -c release
  BIN_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"
fi

if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: expected binary at $BIN_PATH" >&2
  exit 1
fi

if strings "$BIN_PATH" | grep -qE '^(AIza[0-9A-Za-z_-]{20,}|AQ\.[0-9A-Za-z_-]{20,}|sk-proj-[0-9A-Za-z_-]{15,}|sk-ant-[0-9A-Za-z_-]{15,})'; then
  echo "Error: API key pattern detected in compiled binary! Aborting distribution build." >&2
  exit 1
fi

CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_BUNDLE" "$ZIP_PATH" "$DMG_PATH"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>DecisionCompiler</string>
    <key>CFBundleIdentifier</key>
    <string>com.decisioncompiler.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>DecisionCompiler</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

echo "Signing $APP_BUNDLE with '$SIGN_IDENTITY'..."
if [[ "$SIGN_IDENTITY" == Developer\ ID\ Application:* ]]; then
  codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
else
  codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
fi

codesign --verify --deep --strict "$APP_BUNDLE"

echo "Packaging $ZIP_PATH..."
ditto -c -k --keepParent "$APP_BUNDLE" "$ZIP_PATH"

echo "Packaging $DMG_PATH..."
DMG_ROOT="$STAGE_DIR/dmg-root"
mkdir -p "$DMG_ROOT"
cp -R "$APP_BUNDLE" "$DMG_ROOT/${APP_NAME}.app"
ln -s /Applications "$DMG_ROOT/Applications"
hdiutil create -volname "Decision Compiler" -srcfolder "$DMG_ROOT" -ov -format UDZO "$DMG_PATH" >/dev/null

if [[ "$SIGN_IDENTITY" == Developer\ ID\ Application:* ]]; then
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG_PATH"
fi

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  if [[ "$SIGN_IDENTITY" != Developer\ ID\ Application:* ]]; then
    echo "Error: NOTARY_PROFILE requires a 'Developer ID Application' certificate." >&2
    exit 1
  fi
  echo "Submitting $DMG_PATH to Apple Notarization service (profile: $NOTARY_PROFILE)..."
  xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
  echo "Stapling notarization ticket to $DMG_PATH..."
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler staple "$APP_BUNDLE"
  rm -f "$ZIP_PATH"
  ditto -c -k --keepParent "$APP_BUNDLE" "$ZIP_PATH"
  spctl -a -vv -t open --context context:primary-signature "$DMG_PATH" || true
fi

echo ""
echo "Shareable key-free artifacts ready:"
echo "  App: $APP_BUNDLE"
echo "  ZIP: $ZIP_PATH"
echo "  DMG: $DMG_PATH"
