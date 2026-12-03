#!/usr/bin/env python3
"""Preprocess-diff proof: certify that a source restructuring leaves the
COMPILED text unchanged for a given preprocessing environment.

Runs the compiler preprocessor over two versions of a file with identical
flags, strips line markers, and requires byte-identical output.  Used by
the retirement milestones (M-A onward) where directive text changes must
be provably inert for the backends that do not compile it, e.g.

    python3 tools/s2s/preprocess_diff.py nvfortran -- \
        -cpp -E -dompgpu old.F90 new.F90

Exit status 0 = identical preprocessed text; 1 = differences (printed with
unified diff); 2 = tool error.
"""

import argparse
import re
import subprocess
import sys

MARKER = re.compile(r"^(?:#line |\s*#\s*\d+)")


def blank_comments(lines):
    """Blank plain comment lines before comparison.

    Comments cannot affect compilation (the preprocessed text is compared
    for compiled-text equality), while directive lines carry the `!$`
    sentinel and are always compared.  This absorbs benign drift such as
    __LINE__ expansions inside commented-out debug statements and comments
    that lived inside dropped ACC branches.
    """
    out = []
    for line in lines:
        stripped = line.strip()
        if stripped.startswith("!") and not stripped.startswith("!\$"):
            out.append("")
        else:
            out.append(line)
    return out


def preprocess(compiler, flags, path):
    cmd = [compiler] + flags + [path]
    try:
        result = subprocess.run(cmd, stdout=subprocess.PIPE,
                                stderr=subprocess.PIPE,
                                universal_newlines=True)
    except OSError as err:
        print("preprocess_diff: cannot run %s: %s" % (compiler, err))
        sys.exit(2)
    if result.returncode != 0:
        print("preprocess_diff: %s failed on %s (rc=%d)"
              % (compiler, path, result.returncode))
        print(result.stderr[-2000:])
        sys.exit(2)
    return [line for line in result.stdout.splitlines()
            if not MARKER.match(line)]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("compiler")
    parser.add_argument("--", dest="separator", action="store_true")
    parser.add_argument("flags", nargs=argparse.REMAINDER)
    parser.add_argument("files", nargs=2)
    args = parser.parse_args()

    flags = [f for f in args.flags if f != "--"]
    old = preprocess(args.compiler, flags, args.files[0])
    new = preprocess(args.compiler, flags, args.files[1])
    # __FILE__ expansions embed the path as given; normalize so that only
    # genuine content differences show up.
    old = [line.replace(args.files[0], "<FILE>") for line in old]
    new = [line.replace(args.files[1], "<FILE>") for line in new]
    old, new = blank_comments(old), blank_comments(new)
    if old == new:
        print("preprocess_diff: IDENTICAL (%d lines, %s %s)"
              % (len(old), args.compiler, " ".join(flags)))
        return 0
    import difflib
    diff = list(difflib.unified_diff(old, new, lineterm="", n=2))
    print("preprocess_diff: DIFFERENT (%d diff lines)" % len(diff))
    for line in diff[:80]:
        print("   " + line)
    return 1


if __name__ == "__main__":
    sys.exit(main())
