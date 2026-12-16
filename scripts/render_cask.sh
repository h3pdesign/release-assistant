#!/usr/bin/env bash
# Prints the Homebrew cask for one release.
# Usage: scripts/render_cask.sh <tag> <sha256>
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TAG="${1:?Usage: render_cask.sh <tag> <sha256>}"
SHA256="${2:?Usage: render_cask.sh <tag> <sha256>}"
[[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$ ]] || die "Invalid tag: $TAG"
[[ "$SHA256" =~ ^[0-9a-f]{64}$ ]] || die "Invalid SHA256: $SHA256"
REPOSITORY="${GITHUB_REPOSITORY:-h3pdesign/release-assistant}"

cat <<CASK
cask "release-assistant" do
  version "${TAG#v}"
  sha256 "$SHA256"

  url "https://github.com/$REPOSITORY/releases/download/$TAG/$ZIP_NAME"
  name "$APP_NAME"
  desc "Run and check a script-based release pipeline"
  homepage "https://github.com/$REPOSITORY"

  depends_on macos: ">= :tahoe"

  app "$APP_NAME.app"
end
CASK
