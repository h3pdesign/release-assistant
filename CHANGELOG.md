# Changelog

All notable changes to Release Assistant are documented here. Release sections use the form
`## [vMAJOR.MINOR.PATCH] - YYYY-MM-DD`, which the release preflight checks for.

## [v0.2.0] - 2026-12-16

### Changed

- Redesigned the window for the current macOS design: standard unified toolbar, system materials,
  grouped cards, system typography and a resizable layout that works from 760 pt wide.
- Runner, Dry-Run, Notarize and Hosted options, GitHub status, Help and Run now live in the toolbar.
- Added a Release menu with keyboard shortcuts (Run Dry-Run, Run Release, Stop, Refresh Project).
- Release Tag, Release Date, Zip Path and SHA256 can be edited; SHA256 can be computed from the zip.
- Minimum system version is macOS 26, consistently in the project and Info.plist.

### Fixed

- Git and GitHub checks no longer run on the main thread on every keystroke or toggle; the repository
  is read once in the background and the checklist is derived from that snapshot.
- Release scripts now find Homebrew tools such as `gh` when the app is launched from Finder.
- A repository without release scripts (remote-workflow only) is no longer replaced by another project.
- Switching repositories no longer keeps the previous project's date and zip name.
- A folder that is not a Git repository no longer passes the clean-tree and tag checks.
- Manual release title and cask path are derived from the selected project instead of being hard-coded.
- Long command output is appended in batches and capped, and a running command can be stopped.

### Added

- CI and release workflows for this repository (`pre-release-ci.yml`, `release-notarized.yml`) and the
  matching `scripts/` (build, package, preflight, release pipeline).
- Homebrew tap workflow that publishes the `release-assistant` cask after each release.
