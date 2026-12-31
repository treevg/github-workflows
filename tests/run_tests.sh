#!/usr/bin/env bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
RELEASE_SCRIPT="$REPO_ROOT/.github/scripts/release_version.py"

TOTAL_TESTS=0
PASSED_TESTS=0
FAILED_TESTS=0

run_test() {
  local test_name="$1"
  TOTAL_TESTS=$((TOTAL_TESTS + 1))
  echo -n "Running $test_name... "

  local temp_dir
  temp_dir=$(mktemp -d)

  # Run the test outside of an `if` condition: bash ignores `set -e` inside conditions,
  # so a failing assertion in the middle of a test would go unnoticed.
  local status=0
  set +e
  (set -e; cd "$temp_dir"; "$test_name" "$temp_dir")
  status=$?
  set -e

  if [ "$status" -eq 0 ]; then
    echo "✓ PASSED"
    PASSED_TESTS=$((PASSED_TESTS + 1))
  else
    echo "✗ FAILED"
    FAILED_TESTS=$((FAILED_TESTS + 1))
  fi
  rm -rf "$temp_dir"
}

init_repo() {
  local dir="$1"
  local tag="${2:-v1.0.0}"
  git init -b main "$dir" >/dev/null 2>&1 || git init "$dir" >/dev/null 2>&1
  git -C "$dir" config user.name "Test User"
  git -C "$dir" config user.email "test@example.com"
  git -C "$dir" add CHANGELOG.md
  git -C "$dir" commit -m "initial commit" >/dev/null 2>&1
  git -C "$dir" tag "$tag"
}

test_harness_reports_failure_in_the_middle_of_a_test() {
  failing_probe() {
    false
    true
  }
  FAILED_TESTS=0
  run_test failing_probe >/dev/null
  [ "$FAILED_TESTS" -eq 1 ]
}

test_release_detects_patch_from_changelog() {
  local dir="$1"
  cat << 'EOF' > "$dir/CHANGELOG.md"
# Changelog
## [unreleased]
### Fixed
- Resolved crash on startup
EOF
  init_repo "$dir" "v1.0.0"

  local gh_out="$dir/github_output.txt"
  GITHUB_OUTPUT="$gh_out" python3 "$RELEASE_SCRIPT" release >/dev/null 2>&1

  grep -q "^## \[1.0.1\]" "$dir/CHANGELOG.md"
  grep -q "^version=1.0.1$" "$gh_out"
  grep -q "^bump=patch$" "$gh_out"
}

test_release_detects_minor_from_changelog() {
  local dir="$1"
  cat << 'EOF' > "$dir/CHANGELOG.md"
# Changelog
## [unreleased]
### Added
- New export command

### Fixed
- Minor typo
EOF
  init_repo "$dir" "v1.0.0"

  local gh_out="$dir/github_output.txt"
  GITHUB_OUTPUT="$gh_out" python3 "$RELEASE_SCRIPT" release >/dev/null 2>&1

  grep -q "^## \[1.1.0\]" "$dir/CHANGELOG.md"
  grep -q "^version=1.1.0$" "$gh_out"
  grep -q "^bump=minor$" "$gh_out"
}

test_release_detects_major_from_changelog() {
  local dir="$1"
  cat << 'EOF' > "$dir/CHANGELOG.md"
# Changelog
## [unreleased]
### Added
- New command

### Removed
- Legacy CLI flag
EOF
  init_repo "$dir" "v1.2.3"

  local gh_out="$dir/github_output.txt"
  GITHUB_OUTPUT="$gh_out" python3 "$RELEASE_SCRIPT" release --dry-run >/dev/null 2>&1
  grep -q "^version=2.0.0$" "$gh_out"
  grep -q "^bump=major$" "$gh_out"

  # Also verify BREAKING flag elevates a Fixed entry to major
  cat << 'EOF' > "$dir/CHANGELOG.md"
# Changelog
## [unreleased]
### Fixed
- **BREAKING:** Changed default output format
EOF
  : > "$gh_out"
  GITHUB_OUTPUT="$gh_out" python3 "$RELEASE_SCRIPT" release >/dev/null 2>&1
  grep -q "^## \[2.0.0\]" "$dir/CHANGELOG.md"
  grep -q "^version=2.0.0$" "$gh_out"
  grep -q "^bump=major$" "$gh_out"
}

test_release_fails_when_unreleased_empty() {
  local dir="$1"
  cat << 'EOF' > "$dir/CHANGELOG.md"
# Changelog
## [unreleased]
<!-- placeholder comment -->
### Added
---
[unreleased]: https://example.com/compare/v1.0.0...HEAD

## [1.0.0] -- 2026-01-01
### Added
- Initial release
EOF
  init_repo "$dir" "v1.0.0"

  mkdir "$dir/runner_temp"
  if RUNNER_TEMP="$dir/runner_temp" python3 "$RELEASE_SCRIPT" release >/dev/null 2>&1; then
    echo "Expected release to fail when no unreleased entries exist" >&2
    return 1
  fi
  [ ! -e "$dir/runner_temp/release-notes.md" ]

  ! grep -q "^## \[1.0.1\]" "$dir/CHANGELOG.md"
}

test_snapshot_detects_bump_and_falls_back_to_patch() {
  local dir="$1"
  cat << 'EOF' > "$dir/CHANGELOG.md"
# Changelog
## [unreleased]
EOF
  init_repo "$dir" "v2.1.0"

  local output
  # Empty changelog falls back to patch on feature branch
  output=$(python3 "$RELEASE_SCRIPT" snapshot --branch "feature/awesome-tool")
  echo "$output" | grep -q "2.1.1-feature-awesome-tool.1"

  # Empty changelog falls back to patch on main ('rc')
  output=$(python3 "$RELEASE_SCRIPT" snapshot --branch "main")
  echo "$output" | grep -q "2.1.1-rc.1"

  # Added entry infers minor bump
  cat << 'EOF' > "$dir/CHANGELOG.md"
# Changelog
## [unreleased]
### Added
- Support for dark mode
EOF
  output=$(python3 "$RELEASE_SCRIPT" snapshot --branch "main")
  echo "$output" | grep -q "2.2.0-rc.1"

  # Increment existing RC tag
  git -C "$dir" tag "v2.2.0-rc.1"
  output=$(python3 "$RELEASE_SCRIPT" snapshot --branch "main")
  echo "$output" | grep -q "2.2.0-rc.2"

  # Non-default branch uses sanitized branch slug with inferred minor bump
  output=$(python3 "$RELEASE_SCRIPT" snapshot --branch "feature/my_tool")
  echo "$output" | grep -q "2.2.0-feature-my-tool.1"

  # Breaking entry infers major bump
  cat << 'EOF' > "$dir/CHANGELOG.md"
# Changelog
## [unreleased]
### Fixed
- [BREAKING] Drop deprecated v1 endpoint
EOF
  output=$(python3 "$RELEASE_SCRIPT" snapshot --branch "main")
  echo "$output" | grep -q "3.0.0-rc.1"

  # Custom default branch also uses 'rc'
  output=$(python3 "$RELEASE_SCRIPT" snapshot --branch "master" --default-branch "master")
  echo "$output" | grep -q "3.0.0-rc.1"

  # Snapshot leaves CHANGELOG.md untouched
  ! grep -q "^## \[3.0.0" "$dir/CHANGELOG.md"
}

test_dry_run_leaves_changelog_intact() {
  local dir="$1"
  cat << 'EOF' > "$dir/CHANGELOG.md"
# Changelog
## [unreleased]
### Added
- Unreleased feature
EOF
  init_repo "$dir" "v1.0.0"

  local output
  output=$(python3 "$RELEASE_SCRIPT" release --dry-run)
  echo "$output" | grep -q "1.0.0 -> 1.1.0"

  # Ensure changelog was not altered
  grep -q "^## \[unreleased\]" "$dir/CHANGELOG.md"
  ! grep -q "^## \[1.1.0\]" "$dir/CHANGELOG.md"
}

test_legacy_v1_cli_compatibility() {
  local dir="$1"
  cat << 'EOF' > "$dir/CHANGELOG.md"
# Changelog
## [unreleased]
EOF
  init_repo "$dir" "v1.0.0"

  local output
  output=$(python3 "$RELEASE_SCRIPT" snapshot --branch "main" --bump minor)
  echo "$output" | grep -q "1.1.0-rc.1"

  python3 "$RELEASE_SCRIPT" patch >/dev/null 2>&1
  grep -q "^## \[1.0.1\]" "$dir/CHANGELOG.md"
}

test_release_accepts_explicit_version() {
  local dir="$1"
  cat << 'EOF' > "$dir/CHANGELOG.md"
# Changelog
## [unreleased]
### Added
- First beta
EOF
  init_repo "$dir" "v0.1.1"

  local gh_out="$dir/github_output.txt"
  GITHUB_OUTPUT="$gh_out" python3 "$RELEASE_SCRIPT" release --version v0.9.0 --dry-run >/dev/null
  grep -q "^version=0.9.0$" "$gh_out"

  # A tag on another branch still blocks the version
  git -C "$dir" checkout -q -b other
  git -C "$dir" commit -q --allow-empty -m "other branch"
  git -C "$dir" tag "v0.8.0"
  git -C "$dir" checkout -q -

  # Not newer, malformed and already tagged versions are rejected without touching the changelog
  local bad
  for bad in 0.1.1 0.1.0 0.9 0.9.0-rc.1 '1.0.0;id' 0.8.0; do
    if python3 "$RELEASE_SCRIPT" release --version "$bad" >/dev/null 2>&1; then
      echo "Expected version '$bad' to be rejected" >&2
      return 1
    fi
  done
  git -C "$dir" diff --exit-code >/dev/null

  python3 "$RELEASE_SCRIPT" release --version 0.9.0 >/dev/null
  grep -q "^## \[0.9.0\]" "$dir/CHANGELOG.md"
}

test_breaking_change_before_v1_is_a_minor_bump() {
  local dir="$1"
  cat << 'EOF' > "$dir/CHANGELOG.md"
# Changelog
## [unreleased]
### Removed
- Legacy flag
EOF
  init_repo "$dir" "v0.4.2"

  local output
  output=$(python3 "$RELEASE_SCRIPT" release --dry-run)
  echo "$output" | grep -q "0.4.2 -> 0.5.0"
  output=$(python3 "$RELEASE_SCRIPT" snapshot --branch main)
  echo "$output" | grep -q "0.5.0-rc.1"

  git -C "$dir" tag "v1.0.0"
  output=$(python3 "$RELEASE_SCRIPT" release --dry-run)
  echo "$output" | grep -q "1.0.0 -> 2.0.0"
}

test_release_notes_contain_unreleased_entries_only() {
  local dir="$1"
  cat << 'EOF' > "$dir/CHANGELOG.md"
# Changelog
## [unreleased]
<!-- placeholder -->
### Added
- New export command

## [1.0.0] -- 2026-01-01
### Added
- Initial release
EOF
  init_repo "$dir" "v1.0.0"

  mkdir "$dir/runner_temp"
  local gh_out="$dir/github_output.txt"
  RUNNER_TEMP="$dir/runner_temp" GITHUB_OUTPUT="$gh_out" python3 "$RELEASE_SCRIPT" release >/dev/null
  local notes
  notes=$(sed -n 's/^notes_path=//p' "$gh_out")
  [ "$(cat "$notes")" = "$(printf '### Added\n- New export command')" ]
}

test_workflows_do_not_interpolate_untrusted_input_in_scripts() {
  # Untrusted values may only be assigned to YAML keys (env:, with:), never used inside a shell script.
  local pattern='\$\{\{ *(github\.event\.pull_request\.|github\.(head|base)_ref|github\.ref_name|inputs\.version)'
  local hits
  hits=$(grep -nE "$pattern" "$REPO_ROOT"/.github/workflows/*.yml | grep -vE '^[^:]+:[0-9]+: +[A-Za-z_]+: ' || true)
  if [ -n "$hits" ]; then
    echo "Pass these values via env: instead:" >&2
    echo "$hits" >&2
    return 1
  fi
}

test_workflows_have_no_bump_dropdown() {
  for wf in release.yml snapshot.yml; do
    if grep -Eq '^[[:space:]]*bump:' "$REPO_ROOT/.github/workflows/$wf"; then
      echo "$wf must not define a manual bump input" >&2
      return 1
    fi
    if grep -Eq '^[[:space:]]*type:[[:space:]]*choice' "$REPO_ROOT/.github/workflows/$wf"; then
      echo "$wf must not define a choice dropdown input" >&2
      return 1
    fi
  done
}

test_workflows_checkout_paths_valid() {
  python3 - "$REPO_ROOT/.github/workflows" << 'PYEOF'
import glob
import os
import re
import sys

workflows_dir = sys.argv[1]
workflow_files = sorted(glob.glob(os.path.join(workflows_dir, "*.yml")))
assert workflow_files, f"No workflow files found in {workflows_dir}"

for path in workflow_files:
    with open(path, "r", encoding="utf-8") as f:
        lines = f.readlines()

    in_checkout_step = False
    step_indent = 0
    for idx, line in enumerate(lines, start=1):
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue

        indent = len(line) - len(line.lstrip(" "))
        if re.match(r"^-\s+", stripped):
            in_checkout_step = False
            step_indent = indent

        if re.search(r"uses:\s*actions/checkout@", stripped):
            in_checkout_step = True
            continue

        if in_checkout_step and indent <= step_indent:
            in_checkout_step = False

        if in_checkout_step:
            m = re.match(r"^path:\s*(.+)$", stripped)
            if m:
                checkout_path = m.group(1).strip().strip("'\"")
                if (
                    checkout_path.startswith("/")
                    or checkout_path.startswith("..")
                    or checkout_path.startswith("~")
                    or "runner.temp" in checkout_path
                ):
                    raise AssertionError(
                        f"{os.path.basename(path)}:{idx}: actions/checkout path "
                        f"'{checkout_path}' must be inside $GITHUB_WORKSPACE"
                    )
PYEOF
}

test_reusable_release_workflows_inherit_permissions() {
  for wf in release.yml snapshot.yml; do
    if grep -Eq '^[[:space:]]*permissions:' "$REPO_ROOT/.github/workflows/$wf"; then
      echo "$wf must not declare permissions: so caller scopes (e.g. packages: write) are inherited" >&2
      return 1
    fi
  done
}

test_workflows_use_github_actions_hooks_only() {
  grep -q "uses: ./.github/actions/run-tests" "$REPO_ROOT/.github/workflows/ci.yml"

  for wf in release.yml snapshot.yml; do
    for hook in run-tests prepare-release deploy; do
      grep -q "uses: ./.github/actions/$hook" "$REPO_ROOT/.github/workflows/$wf"
    done
  done

  if grep -rn "\.ci/actions" "$REPO_ROOT/.github/workflows" >/dev/null 2>&1; then
    echo "Workflows must not reference legacy .ci/actions paths" >&2
    return 1
  fi
}

test_snapshot_workflow_never_pushes_branches() {
  grep -q 'git push origin "refs/tags/v\$VERSION"' "$REPO_ROOT/.github/workflows/snapshot.yml"
  if grep -q 'refs/heads/' "$REPO_ROOT/.github/workflows/snapshot.yml"; then
    echo "snapshot.yml must push tags only and never push preparation commits back to branches" >&2
    return 1
  fi
}

test_ci_workflow_defaults_to_ubuntu_only() {
  grep -Fq 'default: '\''["ubuntu-latest"]'\''' "$REPO_ROOT/.github/workflows/ci.yml"
  grep -Fq 'inputs.runners || '\''["ubuntu-latest"]'\''' "$REPO_ROOT/.github/workflows/ci.yml"
  if grep -rni "macos" "$REPO_ROOT/.github/workflows" >/dev/null 2>&1; then
    echo "Workflows must not reference macos runners" >&2
    return 1
  fi
}

echo "=== Running github-workflows Test Suite ==="
run_test test_harness_reports_failure_in_the_middle_of_a_test
run_test test_release_detects_patch_from_changelog
run_test test_release_detects_minor_from_changelog
run_test test_release_detects_major_from_changelog
run_test test_release_fails_when_unreleased_empty
run_test test_snapshot_detects_bump_and_falls_back_to_patch
run_test test_dry_run_leaves_changelog_intact
run_test test_legacy_v1_cli_compatibility
run_test test_release_accepts_explicit_version
run_test test_breaking_change_before_v1_is_a_minor_bump
run_test test_release_notes_contain_unreleased_entries_only
run_test test_workflows_do_not_interpolate_untrusted_input_in_scripts
run_test test_workflows_have_no_bump_dropdown
run_test test_workflows_checkout_paths_valid
run_test test_reusable_release_workflows_inherit_permissions
run_test test_workflows_use_github_actions_hooks_only
run_test test_snapshot_workflow_never_pushes_branches
run_test test_ci_workflow_defaults_to_ubuntu_only

echo ""
echo "Total:  $TOTAL_TESTS"
echo "Passed: $PASSED_TESTS"
echo "Failed: $FAILED_TESTS"

if [ "$FAILED_TESTS" -gt 0 ]; then
  exit 1
fi
