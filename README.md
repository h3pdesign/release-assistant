# Release Assistant

Release Assistant is a macOS app that orchestrates your release pipeline for Xcode-based projects that use `scripts/release_all.sh`.

It is designed to:
- load release defaults from project metadata,
- guide safe release mode selection,
- run release commands with guardrails,
- provide workflow-aware diagnostics,
- and keep an audit trail in the output console for each run.

## What It Manages

- Project discovery and quick project switching.
- Release metadata:
  - version
  - tag
  - release date
  - zip path
  - optional SHA256
- Release context detection:
  - Xcode
  - VS Code
  - GitHub remote
  - host (GitHub.com vs enterprise host)
  - repo visibility (where available)
- Pipeline mode selection:
  - full release
  - dry-run validation
  - notarized vs skipped notarization
  - hosted vs self-hosted workflows
- Output monitoring:
  - progress stages
  - AI-assisted failure hints
  - run audit header

## Expected Repository Layout

Release Assistant expects the selected repo path to contain:

- `scripts/release_all.sh`
- `scripts/release_prep.sh` (optional but expected in standard flow)
- `scripts/setup_release_workflows.sh` (optional, enables one-click template install)
- `.github/workflows/*` files for the selected mode

## Security and Safety Model

Release Assistant uses pre-run guards before executing release commands.

### Input Guards

- Rejects invalid/unsafe values for:
  - repo path
  - release tag
  - release date
- Enforces release date format: `YYYY-MM-DD`.

### Auth Guards

- Requires `gh` authentication when notarized release is enabled.
- Uses host-aware auth check:
  - GitHub.com: `gh auth status`
  - enterprise host: `gh auth status --hostname <host>`

### Workflow Presence Guards

- Validates required workflow files exist before full release starts.
- Blocking behavior if missing, with install guidance.

### Self-hosted Policy Guard

- Blocks self-hosted publishing for public repositories.
- Allows self-hosted for private/internal repositories.

### Command Execution Hardening

- Critical release actions run with `Process(executableURL:arguments:)` style argument passing.
- Avoids unsafe shell string concatenation for main release/install paths.

## Audit Logging

Every run writes a structured header at the top of output:

- timestamp
- repo path
- host
- tag
- mode
- publisher type
- effective command

This helps with operational traceability and incident review.

## Workflow Modes

## Private GitHub / GitHub.com

### Recommended Default

- `Trigger notarized workflow`: enabled
- `Use GitHub-hosted notarized workflow`: enabled
- `Dry-run only`: disabled (for production publish)

### Required Workflows (Full Release)

- `.github/workflows/pre-release-ci.yml`
- `.github/workflows/release-notarized.yml`

### Required Workflows (Dry-run only)

- none required for local validation in app mode

### Why This Is Recommended

- minimal self-hosted exposure,
- simpler credentials and runner management,
- aligns with safer default GitHub-hosted execution.

## GitHub Enterprise

### Recommended Default

- `Trigger notarized workflow`: enabled
- `Use GitHub-hosted notarized workflow`: disabled
- `Dry-run only`: disabled (for production publish)

### Required Workflows (Full Release)

- `.github/workflows/pre-release-ci.yml`
- `.github/workflows/release-notarized-selfhosted.yml`

### One-click Template Installation

Use `Install Workflow Templates` in Release Context:

- for enterprise host, app installs with enterprise profile (`--enterprise-selfhosted`)
- for github.com, app installs default profile

### Enterprise Operational Requirements

- hardened, dedicated self-hosted runners for release jobs,
- strict runner label strategy,
- restricted access to signing secrets,
- controlled environment approvals (for self-hosted release env).

## Release Flow in App

1. Select project and verify repo path.
2. Check `Release Context`:
   - host
   - visibility
   - workflow readiness
   - environment mode recommendation
3. Fill/verify metadata.
4. Optionally run `Preflight Only`.
5. Run:
   - `Run Pipeline Dry-Run` for validation
   - `Run Automated Release` for full release
6. Review output and audit header.

## Advanced Actions

- `Update Cask`:
  - updates Homebrew cask metadata using version + SHA256.
- `Create Release (manual)`:
  - publishes release directly via `gh release`.

Use advanced actions only when standard pipeline cannot be used.

## Troubleshooting

### "Missing required GitHub workflow files for this mode"

- Click `Install Workflow Templates`, or
- add required files under `.github/workflows` manually.

### "GitHub CLI is not authenticated"

- Re-authenticate:
  - `gh auth login` (GitHub.com)
  - `gh auth login --hostname <enterprise-host>` (enterprise)

### Hosted/self-hosted mismatch warnings

- In GitHub.com: prefer hosted notarized mode.
- In enterprise: use self-hosted mode and enterprise templates.

### Release blocked for self-hosted policy

- If repo visibility is public, use hosted mode.

## Best Practices

- Keep release tags semantic (`vX.Y.Z`).
- Keep README/CHANGELOG synced before tagging.
- Use dry-run before production publishing.
- Use dedicated runner labels for enterprise self-hosted jobs.
- Keep notarization credentials scoped to release environments only.

## Limitations

- Assumes a release script-driven repo (`scripts/release_all.sh`).
- Visibility detection depends on `gh` access and repo metadata permissions.
- Output audit log is session/output based unless you export/save it externally.

## Future Improvements (Recommended)

- Optional persistent audit file export (JSON + timestamp).
- Policy profile presets (strict enterprise, strict private).
- Required environment rule check (environment name presence).
- Runner label policy checker against workflow YAML.

