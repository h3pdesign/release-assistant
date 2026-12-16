#!/usr/bin/env bash
# Prints the CHANGELOG.md body for one release tag (used as GitHub release notes).
# Usage: scripts/extract_changelog_section.sh v1.2.3
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TAG="${1:?Usage: extract_changelog_section.sh <tag>}"
CHANGELOG="$ROOT_DIR/CHANGELOG.md"
[ -f "$CHANGELOG" ] || die "CHANGELOG.md not found"

SECTION="$(awk -v tag="$TAG" '
  /^## / {
    if (printing) exit
    if (index($0, "[" tag "]") > 0) { printing = 1; next }
  }
  printing { print }
' "$CHANGELOG")"

[ -n "$(printf '%s' "$SECTION" | tr -d '[:space:]')" ] || die "No CHANGELOG section with content for $TAG"
printf '%s\n' "$SECTION"
