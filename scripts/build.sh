#!/usr/bin/env bash
# Builds the app without code signing. Used by CI and for local verification.
# Usage: scripts/build.sh [Debug|Release]
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

CONFIGURATION="${1:-Debug}"
case "$CONFIGURATION" in
  Debug|Release) ;;
  *) die "Unknown configuration: $CONFIGURATION (use Debug or Release)" ;;
esac

cd "$ROOT_DIR"
echo "Building $APP_NAME ($CONFIGURATION)"
# Set VERBOSE=1 for the full xcodebuild log.
QUIET_FLAG=(-quiet)
if [ -n "${VERBOSE:-}" ]; then
  QUIET_FLAG=()
fi
xcodebuild \
  ${QUIET_FLAG[@]+"${QUIET_FLAG[@]}"} \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration "$CONFIGURATION" \
  -destination "platform=macOS" \
  -derivedDataPath "$DERIVED_DATA" \
  CODE_SIGNING_ALLOWED=NO \
  build

APP_PATH="$DERIVED_DATA/Build/Products/$CONFIGURATION/$APP_NAME.app"
[ -d "$APP_PATH" ] || die "Build finished but $APP_PATH is missing"
echo "Built: $APP_PATH"
