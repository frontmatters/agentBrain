#!/usr/bin/env python3
"""Fail closed when pending personal-vault files declare sealed-space ownership.

Usage: check-vault-space-egress.py --pending|--staged <vault-directory>
Pending inspects modified, staged and untracked files before `git add -A`;
staged reads index blobs so a later worktree edit cannot bypass the commit gate.
"""
import pathlib
import subprocess
import sys


def git(vault, *args):
    return subprocess.run(["git", "-C", str(vault), *args], check=True, capture_output=True).stdout


def paths(vault, mode):
    if mode == "--staged":
        return set(filter(None, git(vault, "diff", "--cached", "--name-only", "-z", "--diff-filter=ACMR").split(b"\0")))
    pending = set()
    for args in (("diff", "--name-only", "-z", "--diff-filter=ACMR"),
                 ("diff", "--cached", "--name-only", "-z", "--diff-filter=ACMR"),
                 ("ls-files", "--others", "--exclude-standard", "-z")):
        pending.update(filter(None, git(vault, *args).split(b"\0")))
    return pending


def owned_note(data):
    # Only YAML frontmatter counts: a quoted example in a note body is not an
    # ownership declaration. The metadata can be on a note with any extension.
    head = data[:65536].decode("utf-8", errors="replace").splitlines()
    if not head or head[0].strip() != "---":
        return False
    for line in head[1:]:
        if line.strip() == "---":
            break
        if line.startswith("space:") and line.partition(":")[2].strip().strip("\"'") not in ("", "null", "~"):
            return True
    return False


def main():
    if len(sys.argv) != 3 or sys.argv[1] not in ("--pending", "--staged"):
        print("usage: check-vault-space-egress.py --pending|--staged <vault-directory>", file=sys.stderr)
        return 2
    mode, vault = sys.argv[1], pathlib.Path(sys.argv[2]).resolve()
    if not (vault / ".git").exists():
        print("space-egress: vault git repository missing; blocked", file=sys.stderr)
        return 1
    bad = []
    try:
        for raw in sorted(paths(vault, mode)):
            rel = raw.decode("utf-8", errors="surrogateescape")
            if rel.startswith("spaces/"):
                continue
            # Binary exports have no frontmatter to inspect. Require an explicit
            # destination outside the personal vault for archives, irrespective
            # of the archive filename or claimed sanitisation.
            if rel.startswith("exports/") and rel.lower().endswith((".zip", ".tar", ".tar.gz", ".tgz", ".7z")):
                bad.append((rel, "archive in personal exports"))
                continue
            if not rel.lower().endswith((".md", ".markdown", ".txt")):
                continue
            if mode == "--staged":
                data = git(vault, "show", ":" + rel)[:65536]
            else:
                target = vault / rel
                if not target.is_file() or target.is_symlink():
                    continue
                with target.open("rb") as f:
                    data = f.read(65536)
            if owned_note(data):
                bad.append((rel, "space metadata outside its space"))
    except (OSError, subprocess.CalledProcessError) as exc:
        print(f"space-egress: could not inspect pending content; blocked ({type(exc).__name__})", file=sys.stderr)
        return 1
    for rel, reason in bad:
        print(f"space-egress: BLOCKED {rel}: {reason}", file=sys.stderr)
    if bad:
        print("Move owner material to vault/spaces/<slug>/ or keep exports outside the personal vault.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
