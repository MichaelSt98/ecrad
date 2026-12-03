#!/usr/bin/env python3
"""Generate the OpenMP-GPU variant of a unified dual-backend source.

Replaces the hand-written OpenMP directive lines inside *simple* backend
guard regions

    #if defined(_OPENACC)
        !$ACC ...               (one complete construct, continuations ok)
    #elif defined(OMPGPU)
        !$OMP ...               (one single-line construct)
    #endif

with the table-driven translation of the ACC construct
(tools/s2s/translate_directives.py).  Regions whose OpenMP side is
multi-line, split across compiler-conditional branches (`#ifdef
__NVCOMPILER` carries per-compiler tuning clauses) or mixed with code are
left untouched: the recorded deviations (classes D1/D2 and the amdflang
data wrapper) live exactly there.  The output therefore differs from the
committed source only where translation is fully mechanical -- on the
current unified files the generated OpenMP lines reproduce the committed
hand text byte for byte, which is itself the result: the table-driven
translation closes the mechanical subset exactly, and the splicer is the
piece the M5 build stage calls.

Self-checks (run with --check):
  - the diff against the input touches only lines inside simple regions;
  - the construct-level pairing validator still passes on the output;
  - regeneration from the output is byte-identical (idempotence, the M5
    determinism gate at tool level).

Usage:
    python3 tools/s2s/generate_omp_variant.py [--check] in.F90 out.F90
"""

import argparse
import difflib
import io
import contextlib
import re
import sys

import translate_directives as td

CPP_IF_OPENACC = re.compile(r"^#\s*if\s+defined\(_OPENACC\)\s*$", re.I)
CPP_ELIF_OMPGPU = re.compile(r"^#\s*elif\s+defined\(OMPGPU\)\s*$", re.I)
CPP_ENDIF = re.compile(r"^#\s*endif\b.*$", re.I)


def find_regions(lines):
    """Simple `#if _OPENACC / #elif OMPGPU / #endif` regions.

    Returns dicts with 0-based spans: region (full #if..#endif),
    acc_span (directive lines only), omp_span (replaceable lines).
    Simple = both branches hold only directive lines, the OMP branch is a
    single line, no nested cpp anywhere in the region.
    """
    regions = []
    i = 0
    n = len(lines)
    while i < n:
        if CPP_IF_OPENACC.match(lines[i].strip()):
            elif_idx = None
            end = None
            nested = False
            j = i + 1
            while j < n:
                stripped = lines[j].strip()
                if CPP_ELIF_OMPGPU.match(stripped):
                    elif_idx = j
                elif CPP_ENDIF.match(stripped):
                    end = j
                    break
                elif stripped.startswith("#"):
                    nested = True
                j += 1
            if elif_idx is not None and end is not None and not nested:
                acc_span = (i + 1, elif_idx - 1)
                omp_span = (elif_idx + 1, end - 1)
                acc_ok = all(
                    lines[k].strip().lower().startswith("!$acc")
                    or not lines[k].strip()
                    for k in range(acc_span[0], acc_span[1] + 1))
                omp_lines = [lines[k].strip() for k in
                             range(omp_span[0], omp_span[1] + 1)
                             if lines[k].strip()]
                # Single complete OMP directive: no continuation lines, and
                # no trailing `&` (which would continue into a following
                # compiler-conditional tuning block -- the recorded D1+D2
                # regions).
                omp_ok = (len(omp_lines) == 1
                          and omp_lines[0].lower().startswith("!$omp")
                          and not omp_lines[0].rstrip().endswith("&"))
                if acc_ok and omp_ok:
                    regions.append({"region": (i, end),
                                    "acc_span": acc_span,
                                    "omp_span": omp_span})
            i = j
        i += 1
    return regions


def wrap_directive(text, sentinel="!$OMP", width=100):
    """Split a logical directive into house-style continuation lines.

    The line before a continuation ends with ` &`; continuation lines are
    the sentinel followed by alignment spaces (the style of the committed
    OpenMP blocks).
    """
    words = text.split()
    if not words:
        return [sentinel]
    lines = []
    current = sentinel + " "
    for word in words:
        candidate = current + word
        if len(candidate) + (2 if word is not words[-1] else 0) > width:
            lines.append(current.rstrip() + " &")
            current = sentinel + "      " + word + " "
        else:
            current = candidate + " "
    lines.append(current.rstrip())
    return lines


def acc_constructs_in(path, lines):
    """Parsed ACC constructs of the file (skips unparsable directives)."""
    constructs = []
    for d in td.scan_file(path):
        if d.family != "acc":
            continue
        try:
            constructs.append(td.parse(d))
        except ValueError:
            continue
    return constructs


def generate(in_path, out_path):
    with open(in_path) as handle:
        lines = handle.read().splitlines()

    regions = find_regions(lines)
    constructs = acc_constructs_in(in_path, lines)

    # Collect replacements against the original line indices, then apply in
    # reverse so earlier spans stay valid when a wrap changes line counts.
    replacements = []
    for region in regions:
        lo, hi = region["acc_span"]
        construct = next(
            (c for c in constructs
             if lo <= c.directive.spans[0][0] - 1 <= hi), None)
        if construct is None:
            continue
        gen = td.translate(construct)
        if gen is None:
            continue
        start, stop = region["omp_span"]
        indent = re.match(r"\s*", lines[start]).group(0)
        new_lines = [indent + l for l in wrap_directive(gen.canonical())]
        if lines[start:stop + 1] != new_lines:
            replacements.append((start, stop, new_lines,
                                 lines[start].strip()))
        else:
            replacements.append((start, stop, new_lines, None))
    replacements.reverse()

    replaced = 0
    notes = []
    for start, stop, new_lines, was in replacements:
        lines[start:stop + 1] = new_lines
        replaced += 1
        if was is not None:
            notes.append((start + 1, was, new_lines[0].strip()))

    with open(out_path, "w") as handle:
        handle.write("\n".join(lines) + "\n")
    print(f"generated {out_path}: {replaced}/{len(regions)} simple regions "
          f"regenerated ({len(constructs)} ACC constructs, "
          f"{len(regions)} simple of them)")
    for lineno, old, new in notes:
        print(f"   NOTE line {lineno}: replaced hand text")
        print(f"     was: {old[:100]}")
        print(f"     now: {new[:100]}")
    return out_path


def check(in_path, out_path):
    """Diff confined to simple regions; pairing intact; idempotent."""
    failures = 0
    with open(in_path) as a, open(out_path) as b:
        a_lines, b_lines = a.read().splitlines(), b.read().splitlines()

    regions = find_regions(a_lines)
    allowed = set()
    for region in regions:
        start, stop = region["omp_span"]
        allowed.update(range(start, stop + 1))

    changed = 0
    for tag, i1, i2, _, _ in difflib.SequenceMatcher(
            None, a_lines, b_lines, autojunk=False).get_opcodes():
        if tag == "equal" or i1 == i2:
            continue
        outside = [k for k in range(i1, i2) if k not in allowed]
        changed += i2 - i1
        if outside:
            failures += 1
            print(f"   CHECK FAILED: changed lines outside simple regions "
                  f"(first at input line {outside[0] + 1})")
            break
    print(f"   diff: {changed} changed lines, all inside the "
          f"{len(regions)} simple regions")

    buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        pair_failures = td.validate([out_path])
    if pair_failures:
        failures += 1
        print("   CHECK FAILED: pairing validator reports failures on output")
        print(buf.getvalue()[-800:])
    else:
        print("   pairing validator clean on the generated file")

    # Idempotence: regenerating from the output must be a fixed point.
    import tempfile
    import os
    fd, tmp = tempfile.mkstemp(suffix=".F90")
    os.close(fd)
    try:
        generate(out_path, tmp)
        with open(out_path) as b, open(tmp) as t:
            if b.read() != t.read():
                failures += 1
                print("   CHECK FAILED: regeneration is not idempotent")
            else:
                print("   idempotence: regeneration is a fixed point")
    finally:
        os.unlink(tmp)

    if failures:
        print(f"CHECK FAILED ({failures})")
        return 1
    print("CHECK PASSED")
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("source")
    parser.add_argument("output")
    args = parser.parse_args()
    generate(args.source, args.output)
    if args.check:
        return check(args.source, args.output)
    return 0


if __name__ == "__main__":
    sys.exit(main())
