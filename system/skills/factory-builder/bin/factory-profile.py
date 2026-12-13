#!/usr/bin/env python3
"""Normalize supported factory layouts for the registry and doctor.

The standard profile is the original lanes/release-directory contract. A
composite factory declares its framework lanes and archive root explicitly.
Unknown profiles are errors, never silently treated as missing lanes.

The profile says WHERE the lanes are. The optional `deliverables` block says
WHAT the factory ships, WHERE, and FROM WHICH LANE; it works beside either
profile. `normalize` passes it through as written, and `deliverable_errors`
checks it, so a malformed block is reported by the doctor instead of stopping
every other script that only needs the lanes.
"""
import json
import os
from pathlib import Path
import sys


def resolve(root, raw):
    if not isinstance(raw, str) or not raw:
        return None
    path = Path(os.path.expanduser(raw))
    return str(path if path.is_absolute() else root / path)


DELIVERABLE_KINDS = ("app", "site", "package", "other")
DELIVERABLE_KEYS = ("id", "kind", "path", "channel", "from", "release", "deploy", "check")
LANES = ("dev", "next", "live")


def deliverable_errors(items):
    """Schema errors in a `deliverables` block, as human-readable strings."""
    if items is None:
        return []
    if not isinstance(items, list):
        return ["deliverables must be an array"]
    errors, seen = [], set()
    for index, item in enumerate(items):
        where = f"deliverables[{index}]"
        if not isinstance(item, dict):
            errors.append(f"{where} must be an object")
            continue
        ident = item.get("id")
        if isinstance(ident, str) and ident.strip():
            where = f"deliverable '{ident}'"
            if ident in seen:
                errors.append(f"{where}: id is not unique")
            seen.add(ident)
        else:
            errors.append(f"{where}: id is required (a non-empty string)")
        for key in sorted(item):
            if key not in DELIVERABLE_KEYS and not key.startswith("//"):
                errors.append(f"{where}: unknown key '{key}'")
        path = item.get("path")
        if not isinstance(path, str) or not path.strip():
            errors.append(f"{where}: path is required (relative to the lane root)")
        elif os.path.isabs(os.path.expanduser(path)):
            errors.append(f"{where}: path must be relative to the lane root, not absolute")
        if item.get("from") not in LANES:
            errors.append(f"{where}: from is required and must be dev, next or live")
        if "kind" in item and item["kind"] not in DELIVERABLE_KINDS:
            errors.append(f"{where}: kind must be one of {', '.join(DELIVERABLE_KINDS)}")
        for key in ("channel", "release", "deploy", "check"):
            if key in item and not isinstance(item[key], str):
                errors.append(f"{where}: {key} must be text")
    return errors


def normalize(root):
    data = json.loads((root / "factory.json").read_text())
    profile = data.get("profile", "standard")
    if profile not in ("standard", "composite"):
        raise ValueError(f"unknown factory profile: {profile}")
    if profile == "standard":
        lanes = data.get("lanes", {})
        releases = "releases"
        project = data.get("project", "")
        test = data.get("commands", {}).get("test", "")
    else:
        lanes = data.get("framework", {})
        releases = data.get("releases", {}).get("root", "")
        project = data.get("obeya", {}).get("project", data.get("project", ""))
        test = data.get("commands", {}).get("test", "")
    if not isinstance(lanes, dict):
        raise ValueError(f"{profile} lanes must be an object")
    dev_branch = lanes.get("devBranch") or data.get("devBranch") or ""
    return {"profile": profile, "project": project,
            "lanes": {name: resolve(root, lanes.get(name)) for name in LANES},
            "devBranch": dev_branch if isinstance(dev_branch, str) else "",
            "releases": resolve(root, releases), "test": test,
            "distribution": bool(data.get("distribution")),
            "deliverables": data.get("deliverables"),
            "backup": data.get("backup"), "laneDrift": data.get("laneDrift"),
            "lanePolicy": data.get("lanePolicy") if isinstance(data.get("lanePolicy"), dict) else {}}


if __name__ == "__main__":
    try:
        print(json.dumps(normalize(Path(sys.argv[1]).resolve())))
    except (OSError, ValueError, TypeError, KeyError) as error:
        print(f"factory-profile: {error}", file=sys.stderr)
        sys.exit(2)
