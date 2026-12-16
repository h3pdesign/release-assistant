#!/usr/bin/env bash
# Checks that the repository is ready to release a tag. Changes nothing.
#
# Usage: scripts/ci/release_preflight.sh <tag> [--allow-dirty] [--allow-existing-tag]
#   --allow-dirty          Do not fail on uncommitted changes (dry-runs).
#   --allow-existing-tag   Do not fail when the tag already exists (CI running on the tag).
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

TAG=""
ALLOW_DIRTY=0
ALLOW_EXISTING_TAG=0
for arg in "$@"; do
  case "$arg" in
    --allow-dirty) ALLOW_DIRTY=1 ;;
    --allow-existing-tag) ALLOW_EXISTING_TAG=1 ;;
    -*) die "Unknown argument: $arg" ;;
    *) [ -z "$TAG" ] || die "Only one tag is accepted"; TAG="$arg" ;;
  esac
done
[ -n "$TAG" ] || die "Usage: release_preflight.sh <tag> [--allow-dirty] [--allow-existing-tag]"

cd "$ROOT_DIR"
echo "Running release preflight for $TAG"
FAILURES=0
fail() {
  echo "  FAIL: $*"
  FAILURES=$((FAILURES + 1))
}
pass() {
  echo "  ok: $*"
}

if [[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$ ]]; then
  pass "tag format"
else
  fail "tag '$TAG' is not semantic (expected vMAJOR.MINOR.PATCH)"
fi

VERSION="$(marketing_version)"
if [ "v$VERSION" = "$TAG" ]; then
  pass "MARKETING_VERSION $VERSION matches the tag"
else
  fail "version mismatch: MARKETING_VERSION is '$VERSION' but the tag is '$TAG'"
fi

if grep -Eq "^## \[$(printf '%s' "$TAG" | sed 's/\./\\./g')\] - [0-9]{4}-[0-9]{2}-[0-9]{2}" CHANGELOG.md 2>/dev/null; then
  if "$ROOT_DIR/scripts/extract_changelog_section.sh" "$TAG" >/dev/null 2>&1; then
    pass "CHANGELOG section"
  else
    fail "CHANGELOG section for $TAG is empty"
  fi
else
  fail "CHANGELOG.md has no '## [$TAG] - YYYY-MM-DD' section"
fi

if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  if [ "$ALLOW_EXISTING_TAG" = 1 ]; then
    pass "tag exists (allowed)"
  else
    fail "tag $TAG already exists"
  fi
else
  pass "tag is available"
fi

if [ -z "$(git status --porcelain)" ]; then
  pass "clean working tree"
elif [ "$ALLOW_DIRTY" = 1 ]; then
  pass "working tree has changes (allowed)"
else
  fail "working tree has uncommitted changes"
fi

for workflow in pre-release-ci.yml release-notarized.yml; do
  if [ -f ".github/workflows/$workflow" ]; then
    pass "workflow $workflow"
  else
    fail "missing .github/workflows/$workflow"
  fi
done

if [ "$FAILURES" -gt 0 ]; then
  echo "ERROR: release preflight failed with $FAILURES problem(s)"
  exit 1
fi
echo "Preflight checks passed"
