#!/usr/bin/env python3
"""Changelog-driven SemVer bumper and Keep a Changelog manager."""

import argparse
import datetime
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

CHANGELOG_PATH = Path("CHANGELOG.md")

SECTION_RANKS = {
    "breaking": 3,
    "breaking change": 3,
    "breaking changes": 3,
    "removed": 3,
    "added": 2,
    "changed": 2,
    "deprecated": 2,
    "fixed": 1,
    "security": 1,
}
RANK_TO_BUMP = {1: "patch", 2: "minor", 3: "major"}

UNRELEASED_HEADING_RE = re.compile(r"^##\s*\[unreleased\]\s*$", re.IGNORECASE | re.MULTILINE)
BREAKING_PREFIX_RE = re.compile(
    r"^\s*(?:[-*+]|\d+\.)\s+(?:\*\*|__)?BREAKING(?:\s+CHANGES?)?(?:\*\*|__)?\s*:(?:\*\*|__)?",
    re.IGNORECASE,
)
BREAKING_TAG_RE = re.compile(r"\[BREAKING(?:\s+CHANGES?)?\]", re.IGNORECASE)
HORIZONTAL_RULE_RE = re.compile(r"^\s*(?:[-*_]\s*){3,}$")
LINK_DEF_RE = re.compile(r"^\s*\[[^\]]+\]:\s+\S+")
SEMVER_RE = re.compile(r"^v?(\d+)\.(\d+)\.(\d+)$")


def git(*args):
    """Run a git command and return stdout, or an empty string on error."""
    try:
        return subprocess.check_output(
            ["git", *args],
            stderr=subprocess.DEVNULL,
            text=True,
            errors="replace",
        )
    except Exception:
        return ""


def read_text(path):
    """Read a UTF-8 file if it exists, otherwise return an empty string."""
    return path.read_text(encoding="utf-8") if path.exists() else ""


def extract_unreleased_section(content):
    """Return the body under '## [unreleased]' up to the next level-1/2 heading, or None."""
    match = UNRELEASED_HEADING_RE.search(content)
    if not match:
        return None

    rest = content[match.end():]
    next_heading = re.search(r"^#{1,2}\s+\S", rest, flags=re.MULTILINE)
    return rest[:next_heading.start()] if next_heading else rest


def detect_bump_from_changelog(path=CHANGELOG_PATH):
    """
    Inspect '## [unreleased]' in CHANGELOG.md and infer the required SemVer bump:
      - major: '### Breaking' / '### Removed', or any entry with 'BREAKING:' / '[BREAKING]'
      - minor: '### Added', '### Changed', '### Deprecated'
      - patch: '### Fixed', '### Security', or other non-breaking entries

    Returns (bump_level, reasons), or (None, []) when no unreleased entries exist.
    """
    section = extract_unreleased_section(read_text(path))
    if section is None:
        return None, []

    # Strip HTML comments so template placeholders do not count as entries.
    section = re.sub(r"<!--.*?-->", "", section, flags=re.DOTALL)

    bump_rank = 0
    current_section = None
    reasons = []

    def record(rank, reason):
        nonlocal bump_rank
        bump_rank = max(bump_rank, rank)
        if reason not in reasons:
            reasons.append(reason)

    for line in section.splitlines():
        stripped = line.strip()
        if not stripped or HORIZONTAL_RULE_RE.match(stripped) or LINK_DEF_RE.match(stripped):
            continue

        heading_match = re.match(r"^#{3,6}\s+(.+?)\s*$", stripped)
        if heading_match:
            current_section = heading_match.group(1).strip().rstrip("#:").strip().lower()
            continue

        if BREAKING_PREFIX_RE.match(line) or BREAKING_TAG_RE.search(line):
            record(3, "BREAKING flag")

        if current_section and current_section.startswith("breaking"):
            rank = 3
        else:
            rank = SECTION_RANKS.get(current_section, 1)

        reason = f"### {current_section}" if current_section else "unreleased entry"
        record(rank, reason)

    if bump_rank == 0:
        return None, []

    return RANK_TO_BUMP[bump_rank], reasons


def limit_bump_before_v1(bump_type, current_version):
    """Treat breaking changes as a minor bump while the project is still at 0.y.z (SemVer, clause 4)."""
    if bump_type == "major" and parse_semver(current_version)[0] == 0:
        return "minor"
    return bump_type


def write_release_notes(path=CHANGELOG_PATH):
    """Write the '## [unreleased]' body to a file outside the repository and return its path."""
    section = extract_unreleased_section(read_text(path)) or ""
    notes = re.sub(r"<!--.*?-->", "", section, flags=re.DOTALL).strip()
    notes_path = Path(os.environ.get("RUNNER_TEMP") or tempfile.mkdtemp()) / "release-notes.md"
    notes_path.write_text(f"{notes}\n" if notes else "", encoding="utf-8")
    return notes_path


def parse_semver(version_str):
    parts = version_str.split(".")
    if len(parts) != 3:
        raise ValueError(f"Version '{version_str}' is not in SemVer format (X.Y.Z)")
    return int(parts[0]), int(parts[1]), int(parts[2])


def get_latest_stable_version():
    """Find the highest stable SemVer tag (X.Y.Z), falling back to CHANGELOG.md then 0.1.0."""
    for tag_args in (("--merged", "HEAD"), ("-l",)):
        stable_tags = []
        for tag in git("tag", *tag_args).splitlines():
            match = SEMVER_RE.match(tag.strip())
            if match:
                stable_tags.append(tuple(int(part) for part in match.groups()))
        if stable_tags:
            major, minor, patch = max(stable_tags)
            return f"{major}.{minor}.{patch}"

    changelog_match = re.search(r"^##\s*\[(\d+\.\d+\.\d+)\]", read_text(CHANGELOG_PATH), re.MULTILINE)
    if changelog_match:
        return changelog_match.group(1)

    return "0.1.0"


def bump_semver(current_version, bump_type):
    major, minor, patch = parse_semver(current_version)
    if bump_type == "major":
        return f"{major + 1}.0.0"
    if bump_type == "minor":
        return f"{major}.{minor + 1}.0"
    if bump_type == "patch":
        return f"{major}.{minor}.{patch + 1}"
    raise ValueError(f"Unknown bump type: '{bump_type}'. Expected 'patch', 'minor', or 'major'.")


def validate_explicit_version(version_str, current_version):
    """Return an explicitly requested version as X.Y.Z, or raise if it is malformed, not newer, or taken."""
    match = SEMVER_RE.match(version_str.strip())
    if not match:
        raise ValueError(f"Version '{version_str}' is not in SemVer format (X.Y.Z).")
    requested = tuple(int(part) for part in match.groups())
    version = ".".join(str(part) for part in requested)
    if requested <= parse_semver(current_version):
        raise ValueError(f"Version {version} must be higher than the latest version {current_version}.")
    if git("tag", "-l", f"v{version}", version).strip():
        raise ValueError(f"Tag for version {version} already exists.")
    return version


def resolve_branch(explicit_branch=None):
    rev_parse_branch = git("rev-parse", "--abbrev-ref", "HEAD").strip()
    if rev_parse_branch == "HEAD":
        rev_parse_branch = ""

    for candidate in (
        explicit_branch,
        os.environ.get("GITHUB_REF_NAME"),
        os.environ.get("BRANCH_NAME"),
        git("branch", "--show-current"),
        rev_parse_branch,
    ):
        if candidate and candidate.strip():
            return candidate.strip()
    return "main"


def compute_snapshot_version(base_stable, branch, bump_type="patch", default_branch="main"):
    bumped_base = bump_semver(base_stable, bump_type)
    if branch.strip() == default_branch.strip():
        label = "rc"
    else:
        label = re.sub(r"[^0-9A-Za-z-]+", "-", branch.strip()).strip("-")
        if not label:
            raise ValueError(f"Pre-release label '{branch}' contains no valid SemVer characters.")

    tag_pattern = re.compile(rf"^v?{re.escape(bumped_base)}-{re.escape(label)}\.(\d+)$")
    suffixes = []
    for tag in git("tag", "-l").splitlines():
        match = tag_pattern.match(tag.strip())
        if match:
            suffixes.append(int(match.group(1)))

    next_suffix = max(suffixes, default=0) + 1
    return f"{bumped_base}-{label}.{next_suffix}"


def update_changelog(new_version, path=CHANGELOG_PATH, require_unreleased=True):
    today = datetime.date.today().isoformat()
    new_heading = f"## [{new_version}] -- {today}"

    if not path.exists():
        if require_unreleased:
            raise ValueError(f"Missing '## [unreleased]' heading in {path}.")
        updated = f"# Changelog\n\n## [unreleased]\n\n{new_heading}\n"
    else:
        content = read_text(path)
        if UNRELEASED_HEADING_RE.search(content):
            updated = UNRELEASED_HEADING_RE.sub(f"## [unreleased]\n\n{new_heading}", content, count=1)
        elif require_unreleased:
            raise ValueError(f"Missing '## [unreleased]' heading in {path}.")
        else:
            updated = f"# Changelog\n\n## [unreleased]\n\n{new_heading}\n\n" + content

    path.write_text(updated, encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(
        description="Changelog-driven SemVer bumper and Keep a Changelog manager"
    )
    parser.add_argument(
        "action",
        choices=["release", "snapshot", "patch", "minor", "major"],
        metavar="{release,snapshot}",
        help="Action to perform: 'release' (official release) or 'snapshot' (pre-release)",
    )
    parser.add_argument(
        "--branch",
        default=None,
        help="Branch name for snapshot pre-releases (auto-detected if omitted)",
    )
    parser.add_argument(
        "--default-branch",
        default="main",
        help="Repository default branch name (snapshots from this branch use 'rc', default: main)",
    )
    parser.add_argument(
        "--version",
        default=None,
        help="Exact version for 'release' (X.Y.Z) instead of the bump inferred from CHANGELOG.md",
    )
    # Retained as a hidden legacy option so @v1 workflow callers cloning main keep working.
    parser.add_argument(
        "--bump",
        choices=["patch", "minor", "major"],
        default=None,
        help=argparse.SUPPRESS,
    )
    parser.add_argument(
        "-n",
        "--dry-run",
        action="store_true",
        help="Preview version calculation without modifying CHANGELOG.md",
    )
    args = parser.parse_args()

    current_stable = get_latest_stable_version()
    detected_bump, reasons = detect_bump_from_changelog()
    limited_bump = limit_bump_before_v1(detected_bump, current_stable)
    if limited_bump != detected_bump:
        detected_bump = limited_bump
        reasons.append("minor instead of major before 1.0.0")
    notes_path = None
    prefix = "[Dry Run] " if args.dry_run else ""

    if args.action == "snapshot":
        branch = resolve_branch(args.branch)
        if args.bump:
            resolved_bump = args.bump
            bump_source = "explicit --bump"
        else:
            resolved_bump = detected_bump or "patch"
            bump_source = (
                f"CHANGELOG.md: {', '.join(reasons)}"
                if detected_bump
                else "fallback: no unreleased changelog entries"
            )
        new_version = compute_snapshot_version(
            current_stable,
            branch,
            bump_type=resolved_bump,
            default_branch=args.default_branch,
        )
        print(f"{prefix}Snapshot ('{branch}', bump={resolved_bump} [{bump_source}]): {current_stable} -> {new_version}")
        print(f"{prefix}CHANGELOG.md left untouched for snapshot release.")
    elif args.action == "release":
        if not detected_bump:
            print(
                f"Error: No unreleased entries found under '## [unreleased]' in {CHANGELOG_PATH}. "
                "Add entries under ### Breaking, ### Removed, ### Added, ### Changed, "
                "### Deprecated, ### Fixed, or ### Security before releasing.",
                file=sys.stderr,
            )
            sys.exit(1)

        if args.version:
            resolved_bump = "explicit"
            try:
                new_version = validate_explicit_version(args.version, current_stable)
            except ValueError as error:
                print(f"Error: {error}", file=sys.stderr)
                sys.exit(1)
            bump_source = "--version"
        else:
            resolved_bump = detected_bump
            new_version = bump_semver(current_stable, resolved_bump)
            bump_source = f"CHANGELOG.md: {', '.join(reasons)}"
        print(f"{prefix}Release (bump={resolved_bump} [{bump_source}]): {current_stable} -> {new_version}")
        # Before update_changelog(), which moves the entries under the new version heading.
        notes_path = write_release_notes()
        if args.dry_run:
            print(f"{prefix}CHANGELOG.md would be updated with: ## [{new_version}] -- {datetime.date.today().isoformat()}")
        else:
            update_changelog(new_version)
    else:
        # Legacy explicit bump action (patch/minor/major) for @v1 workflow compatibility.
        resolved_bump = args.action
        new_version = bump_semver(current_stable, resolved_bump)
        print(f"{prefix}Release (bump={resolved_bump} [explicit]): {current_stable} -> {new_version}")
        notes_path = write_release_notes()
        if args.dry_run:
            print(f"{prefix}CHANGELOG.md would be updated with: ## [{new_version}] -- {datetime.date.today().isoformat()}")
        else:
            update_changelog(new_version, require_unreleased=False)

    github_output = os.environ.get("GITHUB_OUTPUT")
    if github_output:
        with open(github_output, "a", encoding="utf-8") as f:
            f.write(f"version={new_version}\n")
            f.write(f"bump={resolved_bump}\n")
            if notes_path:
                f.write(f"notes_path={notes_path}\n")

    status_msg = "previewed" if args.dry_run else "prepared"
    print(f"Version v{new_version} {status_msg} successfully.")


if __name__ == "__main__":
    main()
