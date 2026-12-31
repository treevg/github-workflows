# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [unreleased]

## [3.2.0] -- 2026-12-31
### Changed
- `ci.yml` now defaults `runners` to `["ubuntu-latest"]` instead of running on macOS as well.

## [3.1.0] -- 2026-12-23
### Added
- Added `.gitignore` covering OS, editor/IDE (`.vscode/`), Python, and local environment files.

### Changed
- `snapshot.yml` no longer pushes `prepare-release` commits back to any branch (including feature and stacked PR branches); only the annotated `v<version>` tag is pushed so open PRs, CI checks, and stacked child branches stay clean.

## [3.0.0] -- 2026-12-22
### Changed
- **BREAKING:** Project customization hooks are now loaded from `.github/actions/{run-tests,prepare-release,deploy}/action.yml` across `ci.yml`, `release.yml`, and `snapshot.yml`.
- Split `snapshot.yml` into `snapshot` and `publish` jobs so tags (and non-default branch prep commits) are pushed atomically before running the staging `deploy` hook from a fresh tag checkout and publishing the GitHub Pre-Release.
- Upgraded `actions/checkout` and `actions/setup-python` to `@v7` (Node 24 runtime).

### Removed
- Removed support for legacy `.ci/actions/` hook paths; consumer repositories upgrading to `@v3` must move local composite actions to `.github/actions/`.

## [2.1.0] -- 2026-12-22
### Added
- `version` input in `release.yml` (`--version` in `release_version.py`) to release an exact version such as `0.9.0` instead of the inferred bump.
- `version` output in `release.yml` and `snapshot.yml`, so caller workflows can deploy exactly that version.
- `runners` input in `ci.yml` to choose the test matrix.
- Self-test workflow that runs `snapshot.yml` as a dry run on every pull request.

### Changed
- `release.yml` pushes commit and tag atomically before it deploys and publishes. Deployment, GitHub Release and floating major tag moved to a second job that can be re-run on its own. The `deploy` hook now starts from a fresh checkout of the release tag.
- While a project is at `0.y.z`, breaking changes and removals bump the minor version instead of jumping to `1.0.0`.
- Releases and snapshots of a repository no longer run in parallel with another run of the same kind, and all jobs have a timeout.

### Fixed
- GitHub Releases now contain the changelog entries; `release_version.py` never set the `notes_path` that `release.yml` expected.
- The test runner reports assertions that fail in the middle of a test. Before, only the last command of a test counted.
- `release_version.py` is loaded from the same repository and commit as the workflow instead of the latest `main` of `treevg/github-workflows`.
- README examples grant `contents: write` and no longer pass all secrets.

### Security
- The changelog check no longer inserts the pull request title into a shell script, where a crafted title could run commands.

## [2.0.0] -- 2026-12-21
### Changed
- Replaced manual `bump` dropdown selection in `release.yml`, `snapshot.yml`, and `release_version.py` with automatic changelog-driven SemVer bump detection (`detect_bump_from_changelog`) from `## [unreleased]` in `CHANGELOG.md`.

### Removed
- Removed the `bump` input from `release.yml` and `snapshot.yml` (`workflow_call` and `workflow_dispatch`); official releases now require unreleased entries in `CHANGELOG.md`, while snapshots infer the bump from `CHANGELOG.md` and fall back to `patch` when empty.

## [1.2.0] -- 2026-12-13
### Added
- Added optional `bump` (`patch`, `minor`, `major`, default `patch`) input to `snapshot.yml` and `release_version.py` for targeting minor/major pre-release versions.

### Changed
- Snapshots triggered from the default branch (e.g. `main`) now use `rc` as the pre-release identifier (e.g. `v1.2.0-rc.1`), while snapshots from other branches continue using the sanitized branch name.
- `snapshot.yml` no longer pushes `prepare-release` commits back to the default branch (e.g. `main`), avoiding branch-protection failures and keeping default-branch history clean while still tagging the prepared snapshot commit.

## [1.1.0] -- 2026-12-13
### Added
- Added optional `update_major_tag` input to `release.yml` to automatically force-update the floating major version tag (e.g. `v1`) on release (`default: true` for direct `workflow_dispatch`, `default: false` for `workflow_call` consumers).

### Fixed
- Removed hardcoded `permissions:` blocks from `snapshot.yml` and `release.yml` so reusable workflow calls inherit all token permissions granted by callers (such as `packages: write` for container/package deploys) without breaking callers that only grant `contents: write`.

## [1.0.1] -- 2026-12-13
### Fixed
- Fixed `Checkout Framework Tools` in `snapshot.yml` and `release.yml` failing on consumer repositories because `actions/checkout@v4` rejects paths outside `$GITHUB_WORKSPACE` (`${{ runner.temp }}`); replaced with a shallow `git clone` into `${{ runner.temp }}/github-workflows`.

## [1.0.0] -- 2026-11-27

### Added
- Initial release of `github-workflows`.
- Reusable cross-platform matrix CI workflow (`.github/workflows/ci.yml`).
- Reusable SemVer release workflow with automated changelog management (`.github/workflows/release.yml`).
- Reusable branch snapshot pre-release workflow (`.github/workflows/snapshot.yml`).
- Standalone release version bumper script (`.github/scripts/release_version.py`).
- Automated test suite for release script and version calculation (`tests/run_tests.sh`).
