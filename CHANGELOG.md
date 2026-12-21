# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [unreleased]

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
