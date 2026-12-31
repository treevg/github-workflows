# github-workflows

A centralized repository hosting production-ready, reusable GitHub Actions workflows (`workflow_call`) for automated testing, SemVer releases, branch snapshot pre-releases, and deployment orchestration.

Consumer repositories reference these workflows directly with **~5 lines of YAML** instead of duplicating workflow logic across every project.

---

## The Reusable Workflows

| Workflow | File | Description | Triggers |
| :--- | :--- | :--- | :--- |
| **🧪 CI** | `.github/workflows/ci.yml` | Configurable test matrix (default: Ubuntu) and PR changelog linter. | `workflow_call`, `push`, `pull_request` |
| **🏷️ Release** | `.github/workflows/release.yml` | Changelog-driven SemVer bumping, changelog promotion, test/prep hooks, atomic commit/tag push, then deploy hook and GitHub Release. | `workflow_call`, `workflow_dispatch` |
| **📸 Snapshot** | `.github/workflows/snapshot.yml` | Changelog-driven pre-release (`1.3.4-rc.1` on `main`, `1.3.4-feature-name.1` on feature branches; falls back to `patch`), staging deploy hook, and GitHub Pre-Release. | `workflow_call`, `workflow_dispatch` |

---

## Consumer Repository Setup

In any consumer repository, simply add the caller workflows inside `.github/workflows/`:

### 1. `.github/workflows/ci.yml`
```yaml
name: 🧪 CI

on:
  push:
    branches: [ main ]
  pull_request:
    branches: [ main ]
  workflow_dispatch:

jobs:
  ci:
    uses: treevg/github-workflows/.github/workflows/ci.yml@v3
```

### 2. `.github/workflows/release.yml`
```yaml
name: 🏷️ Release

on:
  workflow_dispatch:
    inputs:
      version:
        description: 'Exact version (X.Y.Z), empty = infer from CHANGELOG.md'
        required: false
        default: ''
        type: string
      dry_run:
        description: 'Dry run (preview release without committing, tagging, or pushing)'
        required: false
        default: false
        type: boolean

permissions:
  contents: write

jobs:
  release:
    uses: treevg/github-workflows/.github/workflows/release.yml@v3
    with:
      version: ${{ inputs.version }}
      dry_run: ${{ inputs.dry_run }}
```

### 3. `.github/workflows/snapshot.yml`
```yaml
name: 📸 Snapshot

on:
  workflow_dispatch:
    inputs:
      run_tests:
        description: 'Run automated test suite before pre-release'
        required: false
        default: true
        type: boolean
      dry_run:
        description: 'Dry run (preview snapshot version without committing, tagging, or pushing)'
        required: false
        default: false
        type: boolean

permissions:
  contents: write

jobs:
  snapshot:
    uses: treevg/github-workflows/.github/workflows/snapshot.yml@v3
    with:
      run_tests: ${{ inputs.run_tests }}
      dry_run: ${{ inputs.dry_run }}
```

> Both workflows automatically infer the SemVer bump (`major`, `minor`, or `patch`) from `## [unreleased]` in `CHANGELOG.md` (snapshots fall back to `patch` when no unreleased entries exist). Snapshots triggered from the default branch (e.g. `main`) use `rc` as the pre-release identifier (e.g. `v1.2.0-rc.1`), while snapshots from other branches use the sanitized branch name (e.g. `v1.2.0-feature-name.1`). Snapshots never push `prepare-release` commits back to any branch — only the annotated `v<version>` tag is pushed, keeping open PRs and stacked branches clean.

---

## Changelog-Driven SemVer Versioning

Instead of manually selecting `major`, `minor`, or `patch` from a workflow dropdown, `.github/scripts/release_version.py` inspects the `## [unreleased]` section of `CHANGELOG.md` (`detect_bump_from_changelog`) and selects the highest applicable SemVer bump:

| SemVer Bump | Triggered By (under `## [unreleased]`) |
| :--- | :--- |
| **Major** (`X.0.0`) | Entries under `### Breaking` / `### Breaking Changes` or `### Removed`, **or** any entry flagged with `BREAKING:`, `BREAKING CHANGE:`, `**BREAKING:**`, or `[BREAKING]` (case-insensitive) |
| **Minor** (`0.Y.0`) | Entries under `### Added`, `### Changed`, or `### Deprecated` |
| **Patch** (`0.0.Z`) | Entries under `### Fixed` or `### Security` (or other non-breaking unreleased entries) |

### Exact version
Pass `version: X.Y.Z` to `release.yml` to skip the inferred bump, for example for a first `0.9.0` or for `1.0.0`. The version must be higher than the latest stable one and not be tagged yet. `CHANGELOG.md` still needs unreleased entries.

### Parsing rules & edge cases
- **Before `1.0.0`**: While the latest version is `0.y.z`, breaking changes bump the minor version. Release `1.0.0` with an exact `version`.
- **Precedence**: `major` > `minor` > `patch` (the highest bump level found in `## [unreleased]` wins).
- **Empty headings & comments are ignored**: Empty `###` sections, HTML comments (`<!-- ... -->`), horizontal rules (`---`), and Markdown link definitions (`[unreleased]: https://...`) do not trigger a bump.
- **Empty `## [unreleased]`**:
  - **Release (`release.yml`)**: Fails with an error so an empty release cannot be published accidentally.
  - **Snapshot (`snapshot.yml`)**: Falls back to `patch` so branch/RC pre-releases still work before changelog entries are written.

---

## Release & Snapshot Order & Re-Runs

Both `release.yml` and `snapshot.yml` run two jobs:

1. **Create Release / Snapshot & Tag**: version, tests, `prepare-release`, then commit and tag in one atomic push.
2. **Deploy & Publish**: checks out the new tag, runs the `deploy` hook, creates the GitHub Release / Pre-Release (official releases prepend changelog entries to GitHub's pull request list) and—on official releases—moves the floating major tag.

If the second job fails, use **Re-run failed jobs**: it repeats the deployment for the same tag. The `deploy` hook starts from a fresh checkout, so it must not rely on untracked files from `run-tests` or `prepare-release`.

Both `release.yml` and `snapshot.yml` return the version as the output `version` (without `v` prefix, also in a dry run). Releases of the same repository run one after another, and so do snapshots.

---

## Project Customization Hooks (`.github/actions/`)

The shared workflows automatically detect and execute project-specific hooks located in `.github/actions/` within the consumer repository:

- **`.github/actions/run-tests/action.yml`**: Custom test execution (pytest, npm test, cargo test, ./tests/run_tests.sh). If omitted, falls back to `tests/run_tests.sh` if present.
- **`.github/actions/prepare-release/action.yml`**: On-the-fly codebase modifications (e.g. bumping package.json, Cargo.toml). Any tracked files modified here are automatically committed before release.
- **`.github/actions/deploy/action.yml`**: Deployment execution for staging (`inputs.target == 'staging'`) and production (`inputs.target == 'production'`).

### Deployments that need custom secrets

The hooks are composite actions: they can use `github.token`, but not the `secrets` context, and the workflows only pass them `target` and `version`. `secrets: inherit` does not change that. If a deployment needs its own secrets (such as `NPM_TOKEN`), run it as a separate job in the caller workflow:

```yaml
jobs:
  release:
    uses: treevg/github-workflows/.github/workflows/release.yml@v3
    with:
      dry_run: ${{ inputs.dry_run }}

  deploy:
    needs: release
    if: ${{ !inputs.dry_run }}
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
        with:
          ref: v${{ needs.release.outputs.version }}
      - run: ./deploy.sh "$VERSION"
        env:
          VERSION: ${{ needs.release.outputs.version }}
          NPM_TOKEN: ${{ secrets.NPM_TOKEN }}
```

---

## CI Runners

`ci.yml` runs on `ubuntu-latest` by default. Projects that need additional or custom runners can override `runners`:

```yaml
    with:
      runners: '["ubuntu-latest", "windows-latest"]'
```

---

## Floating Major Version Tags (`v1`, `v2`, ...)

To review every update yourself, reference a commit SHA instead of `@v3`. `release_version.py` is always loaded from the same repository and commit as the workflow, also in a fork.

Consumer workflows reference `@v3` so they automatically pick up non-breaking fixes and features within the same major version.

`release.yml` supports an optional `update_major_tag` boolean input that force-updates the annotated `v<MAJOR>` tag (e.g. `v3` for `v3.1.0`) to point to each new official release:

- **Direct `workflow_dispatch`** (such as releasing this repository): defaults to `true`, so cutting a release automatically moves `v1` (or `v2`, `v3`, etc.).
- **Reusable `workflow_call`** (consumer repositories): defaults to `false`. Repositories that publish reusable actions or libraries can opt in by passing `update_major_tag: true` under `with:`:

```yaml
jobs:
  release:
    uses: treevg/github-workflows/.github/workflows/release.yml@v3
    with:
      dry_run: ${{ inputs.dry_run }}
      update_major_tag: true
```

---

## Permissions

`release.yml` and `snapshot.yml` intentionally omit a top-level `permissions:` block so reusable workflow calls inherit whatever scopes the caller workflow grants. Caller workflows should grant at least `contents: write`, plus any extra scopes required by `.github/actions/deploy` (for example, `packages: write` when pushing to GHCR).
