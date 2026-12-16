#!/usr/bin/env bash
# Shared settings for the Release Assistant build and release scripts.
# shellcheck disable=SC2034

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="Release Assistant.xcodeproj"
SCHEME="ReleaseAssistant"
APP_NAME="Release Assistant"
ZIP_NAME="Release.Assistant.app.zip"
DERIVED_DATA="${DERIVED_DATA:-$ROOT_DIR/build/DerivedData}"
DIST_DIR="${DIST_DIR:-$ROOT_DIR/dist}"
ENTITLEMENTS="$ROOT_DIR/Resources/ReleaseAssistant.entitlements"
PBXPROJ="$ROOT_DIR/$PROJECT/project.pbxproj"

die() {
  echo "ERROR: $*" >&2
  exit 1
}

marketing_version() {
  sed -n 's/^[[:space:]]*MARKETING_VERSION = \([^;]*\);.*/\1/p' "$PBXPROJ" | head -n 1 | tr -d '"'
}
