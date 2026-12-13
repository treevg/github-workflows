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
  
  if (cd "$temp_dir" && "$test_name" "$temp_dir"); then
    echo "✓ PASSED"
    PASSED_TESTS=$((PASSED_TESTS + 1))
  else
    echo "✗ FAILED"
    FAILED_TESTS=$((FAILED_TESTS + 1))
  fi
  rm -rf "$temp_dir"
}

test_release_version_patch() {
  local dir="$1"
  git init -b main "$dir" >/dev/null 2>&1 || git init "$dir" >/dev/null 2>&1
  git -C "$dir" config user.name "Test User"
  git -C "$dir" config user.email "test@example.com"
  
  cat << 'EOF' > "$dir/CHANGELOG.md"
# Changelog
## [unreleased]
### Added
- Feature 1
EOF
  git -C "$dir" add CHANGELOG.md
  git -C "$dir" commit -m "initial commit" >/dev/null 2>&1
  git -C "$dir" tag "v1.0.0"

  python3 "$RELEASE_SCRIPT" patch >/dev/null 2>&1
  
  # Verify changelog has 1.0.1
  grep -q "## \[1.0.1\]" "$dir/CHANGELOG.md"
}

test_snapshot_version_calculation() {
  local dir="$1"
  git init -b main "$dir" >/dev/null 2>&1 || git init "$dir" >/dev/null 2>&1
  git -C "$dir" config user.name "Test User"
  git -C "$dir" config user.email "test@example.com"
  
  cat << 'EOF' > "$dir/CHANGELOG.md"
# Changelog
## [unreleased]
EOF
  git -C "$dir" add CHANGELOG.md
  git -C "$dir" commit -m "initial commit" >/dev/null 2>&1
  git -C "$dir" tag "v2.1.0"

  # Snapshot on feature branch uses sanitized branch name
  local output
  output=$(python3 "$RELEASE_SCRIPT" snapshot --branch "feature/awesome-tool")
  echo "$output" | grep -q "2.1.1-feature-awesome-tool.1"
}

test_dry_run_leaves_changelog_intact() {
  local dir="$1"
  git init -b main "$dir" >/dev/null 2>&1 || git init "$dir" >/dev/null 2>&1
  git -C "$dir" config user.name "Test User"
  git -C "$dir" config user.email "test@example.com"
  
  cat << 'EOF' > "$dir/CHANGELOG.md"
# Changelog
## [unreleased]
### Added
- Unreleased feature
EOF
  git -C "$dir" add CHANGELOG.md
  git -C "$dir" commit -m "initial commit" >/dev/null 2>&1
  git -C "$dir" tag "v1.0.0"

  python3 "$RELEASE_SCRIPT" minor --dry-run >/dev/null 2>&1
  
  # Ensure changelog was not altered
  grep -q "## \[unreleased\]" "$dir/CHANGELOG.md"
  ! grep -q "## \[1.1.0\]" "$dir/CHANGELOG.md"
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

test_snapshot_rc_on_default_branch_and_bump() {
  local dir="$1"
  git init -b main "$dir" >/dev/null 2>&1 || git init "$dir" >/dev/null 2>&1
  git -C "$dir" config user.name "Test User"
  git -C "$dir" config user.email "test@example.com"

  cat << 'EOF' > "$dir/CHANGELOG.md"
# Changelog
## [unreleased]
EOF
  git -C "$dir" add CHANGELOG.md
  git -C "$dir" commit -m "initial commit" >/dev/null 2>&1
  git -C "$dir" tag "v2.1.0"

  # Snapshot on main uses 'rc'
  local output
  output=$(python3 "$RELEASE_SCRIPT" snapshot --branch "main")
  echo "$output" | grep -q "2.1.1-rc.1"

  # Minor RC pre-release on main
  output=$(python3 "$RELEASE_SCRIPT" snapshot --branch "main" --bump minor)
  echo "$output" | grep -q "2.2.0-rc.1"

  # Increment existing RC tag
  git -C "$dir" tag "v2.2.0-rc.1"
  output=$(python3 "$RELEASE_SCRIPT" snapshot --branch "main" --bump minor)
  echo "$output" | grep -q "2.2.0-rc.2"

  # Major RC pre-release on main
  output=$(python3 "$RELEASE_SCRIPT" snapshot --branch "main" --bump major)
  echo "$output" | grep -q "3.0.0-rc.1"

  # Custom default branch also uses 'rc'
  output=$(python3 "$RELEASE_SCRIPT" snapshot --branch "master" --default-branch "master")
  echo "$output" | grep -q "2.1.1-rc.1"

  # Non-default branch uses sanitized branch slug
  output=$(python3 "$RELEASE_SCRIPT" snapshot --branch "feature/my_tool" --bump minor)
  echo "$output" | grep -q "2.2.0-feature-my-tool.1"
}

echo "=== Running github-workflows Test Suite ==="
run_test test_release_version_patch
run_test test_snapshot_version_calculation
run_test test_snapshot_rc_on_default_branch_and_bump
run_test test_dry_run_leaves_changelog_intact
run_test test_workflows_checkout_paths_valid
run_test test_reusable_release_workflows_inherit_permissions

echo ""
echo "Total:  $TOTAL_TESTS"
echo "Passed: $PASSED_TESTS"
echo "Failed: $FAILED_TESTS"

if [ "$FAILED_TESTS" -gt 0 ]; then
  exit 1
fi
