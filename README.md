# Release Assistant

Release Assistant is a macOS desktop app for running and checking a script-based release pipeline. It helps prepare a project, validate release prerequisites, run a local release script, or dispatch an existing GitHub Actions release workflow.

Use the **Help** button in the app to open this guide.

[![CI](https://github.com/h3pdesign/release-assistant/actions/workflows/pre-release-ci.yml/badge.svg)](https://github.com/h3pdesign/release-assistant/actions/workflows/pre-release-ci.yml)

![Release Assistant main window with project, release context and preflight checks](docs/screenshots/main.png)

## Features

- Preflight checks for the git tree, tag, CHANGELOG entry and workflow files before anything is published.
- Runs a local `scripts/release_all.sh` pipeline or dispatches a GitHub Actions release workflow.
- Dry-run mode that stops before tagging and publishing.
- Reads version, tag, date and artifact names from the Xcode project, CHANGELOG and GitHub.
- Live command output with on-device analysis of failures.

![Output of a pipeline dry-run](docs/screenshots/output.png)

Screenshots show a sample project inside a generic laptop frame.

## Requirements

- macOS 26 or later.
- `git`, and the GitHub CLI (`gh`) for GitHub features.

## Install

Download `Release.Assistant.app.zip` from the [Releases page](https://github.com/h3pdesign/release-assistant/releases) once a release is published, or build from source with `scripts/build.sh Release`.

## Quick Start

1. Select a project or enter its repository path.
2. Verify the detected release context and release metadata.
3. Review the preflight checks in **Actions**.
4. Choose a runner in the top command bar.
5. Run a dry-run first, then run the full release only after all blocking checks pass.

The output card records each command and its result. Use **Copy** to include the output in an issue or release report.

## Project Requirements

The selected path must be a local Git repository. Release Assistant supports either of these release paths.

### Local Scripts

This mode runs scripts from the selected repository. The standard layout is:

```text
scripts/release_all.sh
scripts/release_prep.sh                 optional but recommended
scripts/ci/release_preflight.sh         used by Preflight Only
scripts/setup_release_workflows.sh       enables First-Time Setup
.github/workflows/
```

`release_all.sh` receives the selected release tag and, when set, the release date. The app uses argument-based process execution rather than building a shell command string.

### GitHub Remote Workflow

This mode uses the GitHub CLI to dispatch a workflow in the selected repository. Release Assistant looks for a workflow under `.github/workflows` that:

- uses `workflow_dispatch`, and
- has an input for a release tag.

If the workflow exposes date or dry-run inputs, the app passes those too. The GitHub CLI must be installed and authenticated.

## GitHub Connection

When a GitHub remote is detected, use **Connect** to sign in through the browser. Release Assistant requests the `repo` and `workflow` scopes required to dispatch workflows and inspect repository information.

Use **Refresh** after authenticating. **Workflows** opens the repository’s Actions page in the browser.

For GitHub Enterprise, authentication is checked against the detected hostname.

## First-Time Setup

**First-Time Setup** runs the project’s `scripts/setup_release_workflows.sh` installer when it is available. The installer is owned by the selected repository; review its changes before committing or publishing them.

For GitHub.com, the recommended release configuration is:

- Notarize enabled
- Hosted enabled
- Dry-run disabled only for the final publication

For GitHub Enterprise, a hardened self-hosted release runner may be required. Release Assistant detects the host and recommends the appropriate workflow profile when the project installer supports it.

## Preflight Checks

The app checks these conditions before allowing a release:

- the Git working tree is clean;
- the proposed tag is valid and does not already exist;
- the changelog contains an entry for the tag;
- required workflow files or a dispatchable remote workflow are present;
- repository path, tag, and date contain safe values;
- GitHub CLI authentication is available when a GitHub workflow or notarization is used.

The date format is `YYYY-MM-DD`. Tags should use semantic versioning, for example `v1.4.0`.

## Actions

- **Apply Recommended** selects the safer GitHub-hosted notarized release defaults.
- **Run Pipeline Dry-Run** validates the pipeline without publishing.
- **Run Automated Release** runs the local full pipeline.
- **Run Remote Release** or **Run Remote Dry-Run** dispatches the detected GitHub workflow.
- **Preflight Only** runs `scripts/ci/release_preflight.sh` for the selected tag.

Advanced manual actions are intentionally separate from the normal release path. Use them only when the project’s regular release workflow cannot be used.

## Security Model

Release Assistant does not bypass release safety controls. It rejects unsafe repository paths, tags, and dates before executing a command. It also blocks self-hosted publication for public repositories when notarization is enabled.

The app runs commands in the selected repository and displays the effective command in the output area. Review the selected path, tag, and mode before starting a non-dry-run release.

## Troubleshooting

### No GitHub remote detected

Add a GitHub remote to the selected repository, then use **Refresh**. The app needs an `owner/repository` remote to connect or open workflows.

### GitHub CLI is not authenticated

Use **Connect**, or run one of these commands in Terminal:

```sh
gh auth login
gh auth login --hostname your-github-enterprise-host
```

### No remote release workflow found

Create or install a workflow with `workflow_dispatch` and a tag input, then refresh the project context. If the project provides `scripts/setup_release_workflows.sh`, use **First-Time Setup**.

### Release is blocked

Read the failed check in **Actions**. Resolve the underlying condition, refresh the project, and use a dry-run before trying the final release again.

## Limitations

Release Assistant orchestrates existing release tooling. It does not create signing identities, notarization credentials, GitHub secrets, or a release pipeline from scratch. Those remain the responsibility of the selected project and its release process.

## Building and Releasing Release Assistant

This repository uses the same layout it expects from other projects, so the app can release itself.

```sh
scripts/build.sh Debug                      # unsigned build, also used by CI
scripts/ci/release_preflight.sh v0.2.0      # checks only, changes nothing
scripts/release_all.sh v0.2.0 --dry-run     # preflight, Release build, ad-hoc signed zip in dist/
scripts/release_all.sh v0.2.0 --github-hosted
```

- `.github/workflows/pre-release-ci.yml` lints the scripts and workflows and builds Debug and Release on every push and pull request. On a `v*` tag it also runs the release preflight and uploads an unsigned package.
- `.github/workflows/release-notarized.yml` is dispatched with `release_tag`, `release_date` and `dry_run`. A dry-run builds and packages only. A real run signs with Developer ID, notarizes, staples and publishes the GitHub release with the notes from `CHANGELOG.md`.

A real release needs these repository secrets: `MACOS_CERTIFICATE_P12_BASE64`, `MACOS_CERTIFICATE_PASSWORD` (Developer ID Application certificate), `APPLE_API_KEY_P8_BASE64`, `APPLE_API_KEY_ID` and `APPLE_API_ISSUER_ID` (App Store Connect API key for notarization).

- `.github/workflows/update-homebrew-tap.yml` runs after a published release and writes `Casks/release-assistant.rb` in `h3pdesign/homebrew-tap`. It needs the secret `HOMEBREW_TAP_TOKEN`, a fine-grained token with Contents read and write access to the tap repository.

Before releasing, set `MARKETING_VERSION` to the new version and add a `## [vX.Y.Z] - YYYY-MM-DD` section to `CHANGELOG.md`.
