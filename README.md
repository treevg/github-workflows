# github-workflows

A centralized repository hosting production-ready, reusable GitHub Actions workflows (`workflow_call`) for automated testing, SemVer releases, branch snapshot pre-releases, and deployment orchestration.

Consumer repositories reference these workflows directly with **~5 lines of YAML** instead of duplicating workflow logic across every project.

---

## The Reusable Workflows

| Workflow | File | Description | Triggers |
| :--- | :--- | :--- | :--- |
| **🧪 CI** | `.github/workflows/ci.yml` | Cross-platform test matrix (Ubuntu + macOS) and PR changelog linter. | `workflow_call`, `push`, `pull_request` |
| **🏷️ Release** | `.github/workflows/release.yml` | Git-tag SemVer bumping, changelog promotion, test/prep/deploy hooks, atomic commit/tag, and GitHub Release. | `workflow_call`, `workflow_dispatch` |
| **📸 Snapshot** | `.github/workflows/snapshot.yml` | Pre-release (`1.3.4-rc.1` on `main`, `1.3.4-feature-name.1` on feature branches), staging deploy hook, and GitHub Pre-Release. | `workflow_call`, `workflow_dispatch` |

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
    uses: treevg/github-workflows/.github/workflows/ci.yml@v1
```

### 2. `.github/workflows/release.yml`
```yaml
name: 🏷️ Release

on:
  workflow_dispatch:
    inputs:
      bump:
        description: 'SemVer Version Bump'
        required: true
        default: 'patch'
        type: choice
        options:
          - patch
          - minor
          - major
      dry_run:
        description: 'Dry run (preview release without committing, tagging, or pushing)'
        required: false
        default: false
        type: boolean

jobs:
  release:
    uses: treevg/github-workflows/.github/workflows/release.yml@v1
    with:
      bump: ${{ inputs.bump }}
      dry_run: ${{ inputs.dry_run }}
    secrets: inherit
```

### 3. `.github/workflows/snapshot.yml`
```yaml
name: 📸 Snapshot

on:
  workflow_dispatch:
    inputs:
      bump:
        description: 'Base SemVer bump for pre-release version'
        required: false
        default: 'patch'
        type: choice
        options:
          - patch
          - minor
          - major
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

jobs:
  snapshot:
    uses: treevg/github-workflows/.github/workflows/snapshot.yml@v1
    with:
      bump: ${{ inputs.bump }}
      run_tests: ${{ inputs.run_tests }}
      dry_run: ${{ inputs.dry_run }}
    secrets: inherit
```

> `bump` is optional (defaults to `patch`), so existing callers passing only `run_tests` and `dry_run` continue working unchanged. Snapshots triggered from the default branch (e.g. `main`) use `rc` as the pre-release identifier (e.g. `1.2.0-rc.1`) and never push `prepare-release` commits back to the default branch; snapshots from other branches use the sanitized branch name (e.g. `1.2.0-feature-name.1`).

---

## Project Customization Hooks (`.ci/actions/`)

The shared workflows automatically detect and execute project-specific hooks located in `.ci/actions/` within the consumer repository:

- **`.ci/actions/run-tests/action.yml`**: Custom test execution (pytest, npm test, cargo test, ./tests/run_tests.sh). If omitted, falls back to `tests/run_tests.sh` if present.
- **`.ci/actions/prepare-release/action.yml`**: On-the-fly codebase modifications (e.g. bumping package.json, Cargo.toml). Any tracked files modified here are automatically committed before release.
- **`.ci/actions/deploy/action.yml`**: Deployment execution for staging (`inputs.target == 'staging'`) and production (`inputs.target == 'production'`).

---

## Floating Major Version Tags (`v1`, `v2`, ...)

Consumer workflows reference `@v1` so they automatically pick up non-breaking fixes and features within the same major version.

`release.yml` supports an optional `update_major_tag` boolean input that force-updates the annotated `v<MAJOR>` tag (e.g. `v1` for `v1.2.3`) to point to each new official release:

- **Direct `workflow_dispatch`** (such as releasing this repository): defaults to `true`, so cutting a release automatically moves `v1` (or `v2`, etc.).
- **Reusable `workflow_call`** (consumer repositories): defaults to `false`. Repositories that publish reusable actions or libraries can opt in by passing `update_major_tag: true` under `with:`:

```yaml
jobs:
  release:
    uses: treevg/github-workflows/.github/workflows/release.yml@v1
    with:
      bump: ${{ inputs.bump }}
      dry_run: ${{ inputs.dry_run }}
      update_major_tag: true
    secrets: inherit
```

---

## Permissions

`release.yml` and `snapshot.yml` intentionally omit a top-level `permissions:` block so reusable workflow calls inherit whatever scopes the caller workflow grants. Caller workflows should grant at least `contents: write`, plus any extra scopes required by `.ci/actions/deploy` (for example, `packages: write` when pushing to GHCR).
