#!/usr/bin/env bash
# Runs the complete release pipeline for Release Assistant.
#
# Usage: scripts/release_all.sh <tag> [--date YYYY-MM-DD] [mode]
#
# Modes (one of):
#   --dry-run          Preflight, build and package locally. Creates no tag and publishes nothing.
#   --github-hosted    Push the tag, wait for CI, then run the notarized release workflow on GitHub. (default)
#   --skip-notarized   Push the tag, wait for CI, then publish an ad-hoc signed build from this Mac.
#   --self-hosted, --enterprise-selfhosted
#                      Not configured for this repository.
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TAG=""
RELEASE_DATE=""
MODE="github-hosted"
while [ $# -gt 0 ]; do
  case "$1" in
    --date) RELEASE_DATE="${2:?--date needs a value}"; shift ;;
    --dry-run) MODE="dry-run" ;;
    --github-hosted) MODE="github-hosted" ;;
    --skip-notarized) MODE="skip-notarized" ;;
    --self-hosted|--enterprise-selfhosted) MODE="self-hosted" ;;
    -*) die "Unknown argument: $1" ;;
    *) [ -z "$TAG" ] || die "Only one tag is accepted"; TAG="$1" ;;
  esac
  shift
done
[ -n "$TAG" ] || die "Usage: release_all.sh <tag> [--date YYYY-MM-DD] [--dry-run|--github-hosted|--skip-notarized]"
if [ -n "$RELEASE_DATE" ]; then
  [[ "$RELEASE_DATE" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || die "Release date must use YYYY-MM-DD"
fi
if [ "$MODE" = "self-hosted" ]; then
  echo "ERROR: self-hosted releases are not configured for this repository. Use --github-hosted." >&2
  exit 2
fi

cd "$ROOT_DIR"
echo "Release pipeline for $TAG (mode: $MODE${RELEASE_DATE:+, date: $RELEASE_DATE})"

if [ "$MODE" = "dry-run" ]; then
  "$ROOT_DIR/scripts/ci/release_preflight.sh" "$TAG" --allow-dirty
  "$ROOT_DIR/scripts/package_release.sh"
  echo "Dry-run complete: no tag created, nothing published."
  echo "Done."
  exit 0
fi

command -v gh >/dev/null || die "GitHub CLI (gh) is required"
gh auth status >/dev/null 2>&1 || die "GitHub CLI is not authenticated (run: gh auth login)"
git remote get-url origin >/dev/null 2>&1 || die "No 'origin' remote configured"

"$ROOT_DIR/scripts/ci/release_preflight.sh" "$TAG"

# Returns the id of the newest run of a workflow that started for this release.
wait_for_run() {
  local workflow="$1" event="$2" ref="$3" since="$4" run_id=""
  for _ in $(seq 1 30); do
    run_id="$(gh run list --workflow "$workflow" --event "$event" --branch "$ref" --limit 10 \
      --json databaseId,createdAt \
      --jq "[.[] | select(.createdAt >= \"$since\")] | first | .databaseId // empty")"
    if [ -n "$run_id" ]; then
      printf '%s' "$run_id"
      return 0
    fi
    sleep 5
  done
  return 1
}

HEAD_SHA="$(git rev-parse HEAD)"
BRANCH="$(git rev-parse --abbrev-ref HEAD)"
echo "Pushing $BRANCH and creating tag $TAG at $HEAD_SHA"
git push origin "$BRANCH"
STARTED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
git tag -a "$TAG" -m "Release $TAG"
echo "Created tag $TAG"
git push origin "$TAG"
echo "Tag push completed"

echo "Waiting for pre-release CI"
CI_RUN="$(wait_for_run pre-release-ci.yml push "$TAG" "$STARTED_AT")" || die "pre-release CI did not start for $TAG"
gh run watch "$CI_RUN" --exit-status --interval 15 || die "pre-release CI failed (run $CI_RUN)"
echo "Pre-release CI passed"

if [ "$MODE" = "skip-notarized" ]; then
  "$ROOT_DIR/scripts/package_release.sh"
  NOTES_FILE="$(mktemp)"
  "$ROOT_DIR/scripts/extract_changelog_section.sh" "$TAG" > "$NOTES_FILE"
  gh release create "$TAG" "$DIST_DIR/$ZIP_NAME" "$DIST_DIR/$ZIP_NAME.sha256" \
    --title "$APP_NAME $TAG" --notes-file "$NOTES_FILE"
  rm -f "$NOTES_FILE"
else
  echo "Triggering notarized workflow"
  STARTED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  WORKFLOW_ARGS=(-f "release_tag=$TAG" -f "dry_run=false")
  if [ -n "$RELEASE_DATE" ]; then
    WORKFLOW_ARGS+=(-f "release_date=$RELEASE_DATE")
  fi
  gh workflow run release-notarized.yml --ref "$BRANCH" "${WORKFLOW_ARGS[@]}"
  RELEASE_RUN="$(wait_for_run release-notarized.yml workflow_dispatch "$BRANCH" "$STARTED_AT")" || die "release-notarized workflow did not start"
  echo "Waiting for release-notarized run $RELEASE_RUN"
  gh run watch "$RELEASE_RUN" --exit-status --interval 15 || die "release-notarized workflow failed (run $RELEASE_RUN)"
fi

echo "Verify release asset"
ASSETS="$(gh release view "$TAG" --json assets --jq '.assets[].name')"
grep -Fxq "$ZIP_NAME" <<<"$ASSETS" \
  || die "release $TAG has no $ZIP_NAME asset"
echo "Release $TAG published."
echo "Done."
