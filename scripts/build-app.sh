#!/usr/bin/env bash
set -e
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT"

BUILD_DMG=0
NOTARIZE=0
ENV="production"
for arg in "$@"; do
  if [[ "$arg" == "--dmg" ]]; then BUILD_DMG=1;
  elif [[ "$arg" == "--notarize" ]]; then NOTARIZE=1;
  else ENV="$arg"; fi
done
[[ -z "$ENV" ]] && ENV="production"
# Use default notary profile when --notarize is passed and none set
if [[ "$NOTARIZE" -eq 1 && -z "${NOTARY_KEYCHAIN_PROFILE:-}" ]]; then
  export NOTARY_KEYCHAIN_PROFILE="AC_PASSWORD_KEY"
fi
DIST_DIR="$REPO_ROOT/dist"
mkdir -p "$DIST_DIR"
# First, before anything is built or removed: the app reads where King of Time is from site.json alone, so a missing
# or refused address in .env.$ENV stops the build here.
echo "Writing site.json from .env.$ENV..."
node scripts/write-site-json.js "$ENV" "$DIST_DIR"

echo "Building release binary..."
swift build -c release

BINARY=".build/release/JokerOfTime"
APP_NAME="$DIST_DIR/JokerOfTime.app"
CONTENTS="$APP_NAME/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"

if [[ ! -f "$BINARY" ]]; then
  echo "Build failed: $BINARY not found"
  exit 1
fi

echo "Creating app bundle..."
rm -rf "$APP_NAME"
mkdir -p "$MACOS"
mkdir -p "$RESOURCES"

VERSION=$(node -p "require('$REPO_ROOT/package.json').version || '1.0.0'")
cp "$BINARY" "$MACOS/JokerOfTime"
cp "$REPO_ROOT/Info.plist" "$CONTENTS/"
/usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string $VERSION" "$CONTENTS/Info.plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleVersion string $VERSION" "$CONTENTS/Info.plist"
chmod +x "$MACOS/JokerOfTime"

echo -n "$ENV" > "$RESOURCES/environment.txt"
mv "$DIST_DIR/site.json" "$RESOURCES/site.json"

# Localization (.lproj must be in Contents/Resources for NSLocalizedString)
if [[ -d "$REPO_ROOT/Localization" ]]; then
  for lproj in "$REPO_ROOT/Localization"/*.lproj; do
    [[ -d "$lproj" ]] || continue
    lang=$(basename "$lproj" .lproj)
    mkdir -p "$RESOURCES/$lang.lproj"
    cp -R "$lproj"/* "$RESOURCES/$lang.lproj/"
  done
fi

# App icons: copy .icns for the bundle icon and PNG for internal use.
if [[ -f "$REPO_ROOT/assets/JokerOfTime.icns" ]]; then
  cp "$REPO_ROOT/assets/JokerOfTime.icns" "$RESOURCES/JokerOfTime.icns"
fi
if [[ -f "$REPO_ROOT/assets/JokerOfTime.png" ]]; then
  cp "$REPO_ROOT/assets/JokerOfTime.png" "$RESOURCES/AppIcon.png"
elif [[ -f "$REPO_ROOT/assets/JokerOfTime-AppIcon.png" ]]; then
  cp "$REPO_ROOT/assets/JokerOfTime-AppIcon.png" "$RESOURCES/AppIcon.png"
fi

# Optional: code sign so the keychain won't prompt on first install (item is tied to app identity)
sign_id=""
if [[ -n "$SIGNING_IDENTITY" ]]; then
  sign_id="$SIGNING_IDENTITY"
else
  # Prefer Developer ID Application for distribution; fall back to Apple Development (skip revoked)
  # Use SHA-1 hash (first column) so we're unambiguous when multiple certs share the same name
  ids=$(security find-identity -v -p codesigning 2>/dev/null | grep -v "REVOKED")
  sign_id=$(echo "$ids" | grep "Developer ID Application" | head -1 | sed -E 's/^[[:space:]]*[0-9]+\) ([A-Fa-f0-9]+) .*/\1/')
  [[ -z "$sign_id" ]] && sign_id=$(echo "$ids" | grep "Apple Development" | head -1 | sed -E 's/^[[:space:]]*[0-9]+\) ([A-Fa-f0-9]+) .*/\1/')
fi
if [[ -n "$sign_id" ]]; then
  echo "Signing app with identity: $sign_id"
  # Notarization requires the hardened runtime and a secure timestamp, asked for here rather than left to codesign's
  # default, which may not add one
  CODESIGN_FLAGS=(--force --options runtime --timestamp -s "$sign_id")
  # The main executable, then the bundle
  codesign "${CODESIGN_FLAGS[@]}" "$MACOS/JokerOfTime"
  codesign "${CODESIGN_FLAGS[@]}" "$APP_NAME"
else
  echo "Tip: To avoid keychain 'allow access' on first install, sign the app:"
  echo "  export SIGNING_IDENTITY=\"Apple Development: Your Name (TEAMID)\""
  echo "  then re-run this script."
fi

if [[ "$BUILD_DMG" -eq 1 ]]; then
  echo "Creating DMG..."
  DMG_FINAL="$DIST_DIR/Joker of Time.dmg"
  VOL_NAME="Joker of Time"
  VOL_PATH="/Volumes/$VOL_NAME"

  # Unmount if a previous DMG left the volume mounted (avoids "Operation not permitted")
  if [[ -d "$VOL_PATH" ]]; then
    echo "Unmounting existing '$VOL_NAME' volume..."
    if ! hdiutil detach "$VOL_PATH" -force 2>/dev/null; then
      echo "Could not unmount $VOL_PATH. Eject 'Joker of Time' from Finder, then run this script again."
      exit 1
    fi
  fi
  for f in "$DIST_DIR"/*; do
    [[ "$f" == "$APP_NAME" ]] && continue
    rm -rf "$f"
  done
  rm -f "$DMG_FINAL"

  ln -sf /Applications "$DIST_DIR/Applications"
  if ! hdiutil create -volname "$VOL_NAME" -srcfolder "$DIST_DIR" -ov -format UDZO "$DMG_FINAL"; then
    rm -f "$DIST_DIR/Applications"
    echo "DMG create failed. If you see 'Operation not permitted': eject any 'Joker of Time' volume in Finder, or add Terminal to System Settings → Privacy & Security → Full Disk Access, then try again."
    exit 1
  fi
  rm -f "$DIST_DIR/Applications"

  if [[ -f "$REPO_ROOT/assets/JokerOfTime.icns" ]]; then
    echo "Setting DMG file icon..."
    TEMP_DIR=$(mktemp -d)
    cp "$REPO_ROOT/assets/JokerOfTime.icns" "$TEMP_DIR/icon.icns"
    echo "read 'icns' (-16455) \"icon.icns\";" > "$TEMP_DIR/icon.r"
    (cd "$TEMP_DIR" && xcrun Rez -append icon.r -o "$DMG_FINAL")
    xcrun SetFile -a C "$DMG_FINAL"
    rm -rf "$TEMP_DIR"
  fi

  [[ -n "$sign_id" ]] && codesign --force --timestamp -s "$sign_id" "$DMG_FINAL"

  if [[ -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]]; then
    echo "Submitting DMG for notarization..."
    SUBMIT_OUT=$(mktemp)
    if ! xcrun notarytool submit "$DMG_FINAL" --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" --wait 2>&1 | tee "$SUBMIT_OUT"; then
      echo "Notary submission failed."
      rm -f "$SUBMIT_OUT"
      exit 1
    fi
    if grep -qi "status: Accepted" "$SUBMIT_OUT" || grep -qi "Accepted" "$SUBMIT_OUT"; then
      echo "Stapling notarization ticket..."
      xcrun stapler staple "$DMG_FINAL"
    else
      echo "Notarization was not accepted. Fetching notary log..."
      SUB_ID=$(sed -n 's/.*id: *\([^[:space:]]*\).*/\1/p' "$SUBMIT_OUT" | head -1)
      if [[ -n "$SUB_ID" ]]; then
        xcrun notarytool log "$SUB_ID" --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" 2>&1 || true
      fi
      rm -f "$SUBMIT_OUT"
      exit 1
    fi
    rm -f "$SUBMIT_OUT"
  fi

  echo "Done: dist/JokerOfTime.app, dist/Joker of Time.dmg"
else
  echo "Done: dist/JokerOfTime.app (self-contained)"
fi
echo "Use yarn run build:dmg for a DMG, or yarn run release for a signed + notarized DMG, then yarn run verify-release to check it."
