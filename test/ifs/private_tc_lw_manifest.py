#!/usr/bin/env python3
"""Fail-closed source and build-tree manifest for the private LW audit."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import stat
import subprocess


def git(src, *args):
    return subprocess.check_output(["git", "-C", str(src)] + list(args))


def file_record(path):
    info = path.lstat()
    mode = stat.S_IMODE(info.st_mode)
    if stat.S_ISLNK(info.st_mode):
        data = os.fsencode(os.readlink(path))
        kind = "symlink"
    elif stat.S_ISREG(info.st_mode):
        data = path.read_bytes()
        kind = "file"
    elif stat.S_ISDIR(info.st_mode):
        return {"kind": "directory", "mode": mode}
    else:
        raise ValueError("unsupported file type: " + str(path))
    return {"kind": kind, "mode": mode, "size": len(data),
            "sha256": hashlib.sha256(data).hexdigest()}


def source_manifest(src, revision):
    if git(src, "rev-parse", "HEAD").decode().strip() != revision:
        raise ValueError("source HEAD differs from requested commit")
    if subprocess.call(["git", "-C", str(src), "diff", "--quiet", "HEAD", "--"]) != 0:
        raise ValueError("tracked source/index changed")
    untracked = git(src, "ls-files", "--others", "-z")
    if untracked:
        raise ValueError("untracked source-tree files: " + repr(untracked[:512]))
    entries = git(src, "ls-tree", "-rz", "--full-tree", revision).split(b"\0")
    result = {}
    for entry in filter(None, entries):
        meta, name = entry.split(b"\t", 1)
        mode, kind, oid = meta.decode().split()
        if kind != "blob" or mode not in ("100644", "100755", "120000"):
            raise ValueError("unsupported tracked object: " + repr(entry))
        name = os.fsdecode(name)
        path = src / name
        record = file_record(path)
        if mode == "120000":
            if record["kind"] != "symlink":
                raise ValueError("tracked symlink replaced: " + name)
            data = os.fsencode(os.readlink(path))
        else:
            if record["kind"] != "file" or bool(record["mode"] & 0o111) != (mode == "100755"):
                raise ValueError("tracked file type/mode changed: " + name)
            data = path.read_bytes()
        blob = hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest()
        if blob != oid:
            raise ValueError("tracked content differs from commit: " + name)
        record["git_blob"] = oid
        result[name] = record
    if not result:
        raise ValueError("empty source tree")
    return result


def build_manifest(build):
    result = {".": file_record(build)}
    for root, dirs, files in os.walk(str(build), followlinks=False):
        for name in sorted(dirs + files):
            path = Path(root) / name
            result[str(path.relative_to(build))] = file_record(path)
    if len(result) < 2:
        raise ValueError("empty build tree")
    return result


def make_manifest(src, build, revision):
    src, build = src.resolve(), build.resolve()
    if src == build or src in build.parents or build in src.parents:
        raise ValueError("source and build must be separate trees")
    return {"revision": revision, "source_root": str(src), "build_root": str(build),
            "source": source_manifest(src, revision), "build": build_manifest(build)}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("create", "verify"))
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--build", type=Path, required=True)
    parser.add_argument("--revision", required=True)
    parser.add_argument("--manifest", type=Path, required=True)
    parser.add_argument("--digest")
    args = parser.parse_args()
    target = args.manifest.resolve()
    if any(target == p or p in target.parents for p in (args.source.resolve(), args.build.resolve())):
        raise ValueError("manifest must be outside source and build")
    if args.action == "create":
        if target.exists():
            raise ValueError("refusing to overwrite manifest")
        payload = make_manifest(args.source, args.build, args.revision)
        target.write_text(json.dumps(payload, sort_keys=True, indent=2) + "\n")
    else:
        if not args.digest or hashlib.sha256(target.read_bytes()).hexdigest() != args.digest:
            raise ValueError("manifest digest mismatch")
        payload = json.loads(target.read_text())
        current = make_manifest(args.source, args.build, args.revision)
        if payload != current:
            for section in ("source", "build"):
                old, new = payload.get(section, {}), current[section]
                changed = sorted(k for k in set(old) | set(new) if old.get(k) != new.get(k))
                if changed:
                    raise ValueError(section + " manifest changed: " + repr(changed[:20]))
            raise ValueError("manifest metadata changed")
    print("PASS", args.action, "source", len(payload["source"]), "build", len(payload["build"]))


if __name__ == "__main__":
    main()
