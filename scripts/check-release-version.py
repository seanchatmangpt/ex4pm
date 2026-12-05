#!/usr/bin/env python3
"""Fail closed when the dated ex4pm release graph contains mixed versions."""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

MIX_PROJECTS = [
    Path("mix.exs"),
]

CARGO_PROJECTS = [
    Path("qualification/reference-nif/Cargo.toml"),
    Path("qualification/reference-wasm/Cargo.toml"),
]

VERSION_PATTERNS = [
    re.compile(r'@version\s+"([^"]+)"'),
    re.compile(r'version:\s*"([^"]+)"'),
]
INTERNAL_DEP = re.compile(r'\{:ex4pm(?:_[a-z0-9_]+)?,\s*"~>\s*([0-9]+\.[0-9]+\.[0-9]+)"')
CARGO_VERSION = re.compile(r'^version\s*=\s*"([^"]+)"', re.MULTILINE)


def mix_version(text: str) -> str | None:
    for pattern in VERSION_PATTERNS:
        match = pattern.search(text)
        if match:
            return match.group(1)
    return None


ROOT_VERSION = re.compile(r'@version\s+"([^"]+)"')


def default_expected() -> str | None:
    """Derive the expected release version from root mix.exs @version."""
    mix = Path("mix.exs")
    if not mix.is_file():
        return None
    match = ROOT_VERSION.search(mix.read_text())
    return match.group(1) if match else None


def main() -> int:
    if len(sys.argv) > 1:
        expected = sys.argv[1]
    else:
        derived = default_expected()
        if derived is None:
            print("error: no @version found in mix.exs and no argv override", file=sys.stderr)
            sys.exit(2)
        expected = derived
    failures: list[str] = []
    observed: dict[str, str] = {}

    for path in MIX_PROJECTS:
        if not path.is_file():
            failures.append(f"missing Mix project: {path}")
            continue
        text = path.read_text()
        version = mix_version(text)
        observed[str(path)] = version or "MISSING"
        if version != expected:
            failures.append(f"{path}: project version {version!r} != {expected!r}")
        for dependency_version in INTERNAL_DEP.findall(text):
            if dependency_version != expected:
                failures.append(
                    f"{path}: internal ex4pm dependency {dependency_version!r} != {expected!r}"
                )

    for path in CARGO_PROJECTS:
        if not path.is_file():
            failures.append(f"missing Cargo project: {path}")
            continue
        match = CARGO_VERSION.search(path.read_text())
        version = match.group(1) if match else None
        observed[str(path)] = version or "MISSING"
        if version != expected:
            failures.append(f"{path}: Cargo version {version!r} != {expected!r}")

    result = {
        "standing": "ALIVE" if not failures else "BUILD_BROKEN",
        "expected": expected,
        "observed": observed,
        "failures": failures,
    }
    print(json.dumps(result, indent=2, sort_keys=True))
    return 0 if not failures else 1


if __name__ == "__main__":
    raise SystemExit(main())
