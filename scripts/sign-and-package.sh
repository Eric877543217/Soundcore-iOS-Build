#!/usr/bin/env bash
# Re-sign the Flutter Runner.app with a development certificate + provisioning
# profile supplied as GitHub Actions secrets, then package a dev IPA.
set -euo pipefail

ROOT="${GITHUB_WORKSPACE:-$(pwd)}"
SRC="$ROOT/soundcore"
OUT="$ROOT/build"
APP="$OUT/xcode/Build/Products/Release-iphoneos/Runner.app"

: "${CERT_B64:?IOS_CERTIFICATE_P12_BASE64 missing}"
: "${PROFILE_B64:?IOS_PROVISION_PROFILE_BASE64 missing}"
: "${CERT_PASSWORD:=}"
: "${KEYCHAIN_PASSWORD:=soundcore-ci-keychain}"
: "${TEAM_ID:=}"
: "${BUNDLE_ID:=com.capyvibe.soundcore}"

mkdir -p "$OUT"
echo "$CERT_B64" | base64 --decode > "$OUT/cert.p12"
echo "$PROFILE_B64" | base64 --decode > "$OUT/profile.mobileprovision"

# Decode profile metadata
security cms -D -i "$OUT/profile.mobileprovision" > "$OUT/profile.plist"
PROFILE_UUID="$(/usr/libexec/PlistBuddy -c 'Print :UUID' "$OUT/profile.plist")"
PROFILE_NAME="$(/usr/libexec/PlistBuddy -c 'Print :Name' "$OUT/profile.plist")"
echo "Profile: $PROFILE_NAME ($PROFILE_UUID)"

# Dedicated temporary keychain
KEYCHAIN="$OUT/ios-build.keychain-db"
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security set-keychain-settings -lut 21600 "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security import "$OUT/cert.p12" -k "$KEYCHAIN" -P "$CERT_PASSWORD" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null
security list-keychains -d user -s "$KEYCHAIN" $(security list-keychains -d user | tr -d '"')

# Install provisioning profile where Xcode looks for it
PROFILE_DIR="$HOME/Library/MobileDevice/Provisioning Profiles"
mkdir -p "$PROFILE_DIR"
cp "$OUT/profile.mobileprovision" "$PROFILE_DIR/$PROFILE_UUID.mobileprovision"

echo "==> Compiling with manual signing (team ${TEAM_ID:-auto})"
xcodebuild \
  -workspace "$SRC/ios/Runner.xcworkspace" \
  -scheme Runner \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath "$OUT/xcode" \
  CODE_SIGN_STYLE=Manual \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" \
  PROVISIONING_PROFILE_SPECIFIER="$PROFILE_UUID" \
  CODE_SIGN_IDENTITY="Apple Development" \
  build

[[ -d "$APP" ]] || { echo "error: signed app not found at $APP" >&2; exit 1; }
echo "==> Signed entitlements / signature"
codesign -dvv "$APP" 2>&1 | head -20

echo "==> Packaging dev IPA"
rm -rf "$OUT/ipa-signed"
mkdir -p "$OUT/ipa-signed/Payload"
cp -R "$APP" "$OUT/ipa-signed/Payload/"
(cd "$OUT/ipa-signed" && zip -qr "$ROOT/Soundcore-signed.ipa" Payload)
ls -lh "$ROOT/Soundcore-signed.ipa"
