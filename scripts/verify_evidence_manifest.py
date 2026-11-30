#!/usr/bin/env python3
"""Verify a compliance report pack against its manifest (task T3.08).

    python3 scripts/verify_evidence_manifest.py <pack directory> [--manifest-sha256 <hex>]

Checks that every file listed in manifest.json exists with the recorded size and SHA-256, that the pack holds no file
the manifest does not list, and (with --manifest-sha256, the value recorded in the governance database and the audit
log) that manifest.json itself is the one that was recorded. Exit code 0 when everything verifies, 1 otherwise.
Download a pack with, for example: aws s3 cp --recursive s3://<evidence bucket>/<prefix>/ ./pack/
"""

import argparse
import hashlib
import json
import pathlib
import sys


def sha256_of(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for block in iter(lambda: handle.read(65536), b""):
            digest.update(block)
    return digest.hexdigest()


def verify(pack, manifest_sha256=None):
    """Return a list of problems (empty when the pack verifies)."""
    pack = pathlib.Path(pack)
    manifest_path = pack / "manifest.json"
    if not manifest_path.is_file():
        return ["manifest.json is missing"]
    problems = []
    if manifest_sha256 and sha256_of(manifest_path) != manifest_sha256.lower():
        problems.append("manifest.json does not match the recorded SHA-256")
    try:
        manifest = json.loads(manifest_path.read_text())
    except ValueError as e:
        return [*problems, "manifest.json is not JSON: %s" % e]
    listed = set()
    for entry in manifest.get("files", []):
        name = entry.get("name", "")
        listed.add(name)
        path = pack / name
        if pathlib.PurePosixPath(name).is_absolute() or ".." in pathlib.PurePosixPath(name).parts:
            problems.append("%s: unsafe file name" % name)
        elif not path.is_file():
            problems.append("%s: missing" % name)
        elif path.stat().st_size != entry.get("bytes"):
            problems.append("%s: size %d, manifest says %s" % (name, path.stat().st_size, entry.get("bytes")))
        elif sha256_of(path) != entry.get("sha256"):
            problems.append("%s: SHA-256 does not match the manifest" % name)
    for path in sorted(p for p in pack.rglob("*") if p.is_file()):
        rel = path.relative_to(pack).as_posix()
        if rel != "manifest.json" and rel not in listed:
            problems.append("%s: not in the manifest" % rel)
    if not listed:
        problems.append("the manifest lists no files")
    return problems


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("pack")
    parser.add_argument("--manifest-sha256", default=None)
    args = parser.parse_args(argv)
    problems = verify(args.pack, args.manifest_sha256)
    for p in problems:
        print("FAIL  " + p)
    if not problems:
        print("OK    every file matches manifest.json%s" % (" and the manifest matches the recorded SHA-256" if args.manifest_sha256 else ""))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
