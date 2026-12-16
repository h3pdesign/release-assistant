#!/usr/bin/env bash
# Builds the Release configuration, signs it and writes dist/Release.Assistant.app.zip plus its SHA256.
#
# Usage: scripts/package_release.sh
#
# Environment:
#   SIGN_IDENTITY             Code signing identity. Default "-" (ad-hoc, not for distribution).
#   NOTARY_KEY_PATH           App Store Connect API key (.p8). When set together with
#   NOTARY_KEY_ID             NOTARY_KEY_ID and NOTARY_ISSUER_ID the app is notarized and stapled.
#   NOTARY_ISSUER_ID
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SIGN_IDENTITY="${SIGN_IDENTITY:--}"

"$ROOT_DIR/scripts/build.sh" Release

APP_PATH="$DERIVED_DATA/Build/Products/Release/$APP_NAME.app"
ZIP_PATH="$DIST_DIR/$ZIP_NAME"
mkdir -p "$DIST_DIR"
rm -f "$ZIP_PATH" "$ZIP_PATH.sha256"

echo "Signing with identity: $SIGN_IDENTITY"
if [ "$SIGN_IDENTITY" = "-" ]; then
  codesign --force --sign - --entitlements "$ENTITLEMENTS" "$APP_PATH"
else
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" --entitlements "$ENTITLEMENTS" "$APP_PATH"
fi
codesign --verify --deep --strict "$APP_PATH"

ditto -c -k --keepParent "$APP_PATH" "$ZIP_PATH"

if [ -n "${NOTARY_KEY_PATH:-}" ] && [ -n "${NOTARY_KEY_ID:-}" ] && [ -n "${NOTARY_ISSUER_ID:-}" ]; then
  [ "$SIGN_IDENTITY" != "-" ] || die "Notarization needs a Developer ID identity in SIGN_IDENTITY"
  echo "Submitting to the Apple notary service"
  xcrun notarytool submit "$ZIP_PATH" \
    --key "$NOTARY_KEY_PATH" \
    --key-id "$NOTARY_KEY_ID" \
    --issuer "$NOTARY_ISSUER_ID" \
    --wait
  xcrun stapler staple "$APP_PATH"
  xcrun stapler validate "$APP_PATH"
  # Re-create the archive so it contains the stapled ticket.
  rm -f "$ZIP_PATH"
  ditto -c -k --keepParent "$APP_PATH" "$ZIP_PATH"
  echo "Notarized and stapled"
else
  echo "Notarization skipped (notary credentials not provided)"
fi

(cd "$DIST_DIR" && shasum -a 256 "$ZIP_NAME" > "$ZIP_NAME.sha256")
echo "Package: $ZIP_PATH"
echo "SHA256: $(cut -d ' ' -f 1 "$ZIP_PATH.sha256")"
