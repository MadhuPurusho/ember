#!/usr/bin/env python3
"""Validate the small, versioned weight file proposed for the community engine."""

import json
import math
import pathlib
import re
import sys


def read(path: pathlib.Path) -> dict:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise SystemExit(f"Cannot read {path}: {error}") from error
    if not isinstance(value, dict):
        raise SystemExit(f"{path} must contain a JSON object")
    return value


def version(value: object, label: str) -> str:
    if not isinstance(value, str) or not re.fullmatch(r"[A-Za-z0-9._-]{1,80}", value):
        raise SystemExit(f"{label} must be a short, safe version string")
    return value


def main() -> None:
    if len(sys.argv) != 3:
        raise SystemExit("usage: validate-community-candidate.py BASE.json CANDIDATE.json")

    base = read(pathlib.Path(sys.argv[1]))
    candidate = read(pathlib.Path(sys.argv[2]))
    if base.get("schema_version") != 1 or candidate.get("schema_version") != 1:
        raise SystemExit("Unsupported community champion schema")

    base_version = version(base.get("version"), "Base version")
    candidate_version = version(candidate.get("version"), "Candidate version")
    if candidate_version == base_version:
        raise SystemExit("Candidate version must differ from the current champion")
    if candidate.get("parent_version") != base_version:
        raise SystemExit("Candidate was submitted against a stale or different community champion")

    weights = candidate.get("weights")
    if not isinstance(weights, list) or len(weights) != 13:
        raise SystemExit("Candidate must contain exactly 13 evaluation weights")
    for index, weight in enumerate(weights):
        if isinstance(weight, bool) or not isinstance(weight, (int, float)):
            raise SystemExit(f"Weight {index} is not numeric")
        if abs(weight) > 3000 or not math.isfinite(weight):
            raise SystemExit(f"Weight {index} is outside the accepted finite range")

    print(f"Candidate {candidate_version} is based on {base_version} and has 13 valid weights.")


if __name__ == "__main__":
    main()
