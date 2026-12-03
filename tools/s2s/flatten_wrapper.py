#!/usr/bin/env python3
"""Wrapper flattener for the mcica g-point solvers (M4/M5 S2S tooling).

Generates the explicit-shape `_impl` interface of a derived-type entry
wrapper -- the subroutine head and declarations, plus the wrapper's
dispatch calls -- and either validates it against the hand-written
implementation in the same source file (validate) or emits the flattened
variant of the whole file (generate).

What is derived mechanically (Loki): argument order and member expressions
come from the wrapper's actual call sites; wrapper dummies passed through
are checked against the wrapper signature.  The irreducible flattening
decisions -- dummy renames that avoid clashes (config%n_g_lw -> ng) and the
reordering of assumed-shape extents into (ncol, nlev)-style templates --
are recorded in the scoped per-solver maps below, mirroring the decisions
recorded in the hand implementations.  The normalised diff against the
hand text is the gate: any drift between wrapper, map and implementation
fails.

Generate mode (M5, compile-time S2S) splices the generated head, dummy
declarations and dispatch calls into the file, keeping everything else
(use blocks, bodies, cpp) byte for byte.  The committed line grouping of
each region is derived from the source itself and cross-checked against
the scoped maps, so the emitted variant reproduces the committed source
byte for byte; generation fails on formatting drift, which is exactly the
generated-vs-committed agreement gate until the hand twins are retired.
Every run verifies a round-trip (the output read back must express the
maps) and determinism (two runs byte-identical).  Requires the Loki
environment also for generate (call-site extraction).

Body rewriting (member references inside the implementation body) is out
of scope here: directives live outside Loki's IR (ECRAD_GPU_PORTING.md
section 3) and the hand impl bodies carry hand-tuned kernels.  This tool
covers the interface -- the part S2S can own at development time.

Usage (requires the Loki environment, `source loki-activate`):
    python3 tools/s2s/flatten_wrapper.py validate \
        radiation/radiation_mcica_gpoint_lw.F90 \
        radiation/radiation_mcica_gpoint_sw.F90
    python3 tools/s2s/flatten_wrapper.py generate \
        radiation/radiation_mcica_gpoint_lw.F90 \
        radiation/radiation_mcica_gpoint_sw.F90 --outdir <dir>
"""

import argparse
import os
import re
import sys

import loki.ir as ir
from loki import Sourcefile, Frontend

# ---------------------------------------------------------------------------
# Scoped flattening maps: one entry per generated dummy, in call order.
#
# (dummy, source, kind, dims, intent, optional)
#   dummy    generated _impl dummy name
#   source   member expression at the call site; None = wrapper dummy passed
#            through unchanged; "size(cloud%fraction,1)" = derived extent
#   kind     "int" (jpim), "log", "real" (jprb)
#   dims     None for scalars, else a template over other dummy names
#   intent   "in" or "inout" (inout members come from the flux dummy)
#   optional member is optional: present only in the branch that uses it
# ---------------------------------------------------------------------------

LW_MAP = [
    ("nlev", None, "int", None, "in", False),
    ("ncol", "size(cloud%fraction,1)", "int", None, "in", False),
    ("istartcol", None, "int", None, "in", False),
    ("iendcol", None, "int", None, "in", False),
    ("ng", "config%n_g_lw", "int", None, "in", False),
    ("ncdf", "config%pdf_sampler%ncdf", "int", None, "in", False),
    ("nfsd", "config%pdf_sampler%nfsd", "int", None, "in", False),
    ("ng_if_scattering", "config%n_g_lw_if_scattering", "int", None, "in", False),
    ("n_bands", "config%n_bands_lw", "int", None, "in", False),
    ("n_bands_if_scattering", "config%n_bands_lw_if_scattering", "int", None, "in", False),
    ("use_beta_overlap", "config%use_beta_overlap", "log", None, "in", False),
    ("do_lw_cloud_scattering", "config%do_lw_cloud_scattering", "log", None, "in", False),
    ("do_lw_derivatives", "config%do_lw_derivatives", "log", None, "in", False),
    ("cloud_fraction_threshold", "config%cloud_fraction_threshold", "real", None, "in", False),
    ("cloud_inhom_decorr_scaling", "config%cloud_inhom_decorr_scaling", "real", None, "in", False),
    ("fsd1", "config%pdf_sampler%fsd1", "real", None, "in", False),
    ("inv_fsd_interval", "config%pdf_sampler%inv_fsd_interval", "real", None, "in", False),
    ("i_band_from_reordered_g_lw", "config%i_band_from_reordered_g_lw", "int", "(ng)", "in", False),
    ("pdf_val", "config%pdf_sampler%val", "real", "(ncdf,nfsd)", "in", False),
    ("iseed", "single_level%iseed", "int", "(ncol)", "in", False),
    ("cloud_fraction", "cloud%fraction", "real", "(ncol,nlev)", "in", False),
    ("cloud_fractional_std", "cloud%fractional_std", "real", "(ncol,nlev)", "in", False),
    ("cloud_overlap_param", "cloud%overlap_param", "real", "(ncol,nlev-1)", "in", False),
    ("od", None, "real", "(ng,nlev,istartcol:iendcol)", "in", False),
    ("ssa", None, "real", "(ng_if_scattering,nlev,istartcol:iendcol)", "in", False),
    ("g", None, "real", "(ng_if_scattering,nlev,istartcol:iendcol)", "in", False),
    ("od_cloud", None, "real", "(n_bands,nlev,istartcol:iendcol)", "in", False),
    ("ssa_cloud", None, "real", "(n_bands_if_scattering,nlev,istartcol:iendcol)", "in", False),
    ("g_cloud", None, "real", "(n_bands_if_scattering,nlev,istartcol:iendcol)", "in", False),
    ("planck_hl", None, "real", "(ng,nlev+1,istartcol:iendcol)", "in", False),
    ("emission", None, "real", "(ng,istartcol:iendcol)", "in", False),
    ("albedo", None, "real", "(ng,istartcol:iendcol)", "in", False),
    ("cloud_cover_lw", "flux%cloud_cover_lw", "real", "(ncol)", "inout", False),
    ("lw_dn_surf_clear_g", "flux%lw_dn_surf_clear_g", "real", "(ng,ncol)", "inout", False),
    ("lw_dn_surf_g", "flux%lw_dn_surf_g", "real", "(ng,ncol)", "inout", False),
    ("lw_up_clear", "flux%lw_up_clear", "real", "(ncol,nlev+1)", "inout", False),
    ("lw_dn_clear", "flux%lw_dn_clear", "real", "(ncol,nlev+1)", "inout", False),
    ("lw_up", "flux%lw_up", "real", "(ncol,nlev+1)", "inout", False),
    ("lw_dn", "flux%lw_dn", "real", "(ncol,nlev+1)", "inout", False),
    ("lw_derivatives", "flux%lw_derivatives", "real", "(ncol,nlev+1)", "inout", True),
]

SW_MAP = [
    ("nlev", None, "int", None, "in", False),
    ("ncol", "size(cloud%fraction,1)", "int", None, "in", False),
    ("istartcol", None, "int", None, "in", False),
    ("iendcol", None, "int", None, "in", False),
    ("ng", "config%n_g_sw", "int", None, "in", False),
    ("ncdf", "config%pdf_sampler%ncdf", "int", None, "in", False),
    ("nfsd", "config%pdf_sampler%nfsd", "int", None, "in", False),
    ("n_bands", "config%n_bands_sw", "int", None, "in", False),
    ("use_beta_overlap", "config%use_beta_overlap", "log", None, "in", False),
    ("do_sw_delta_scaling_with_gases", "config%do_sw_delta_scaling_with_gases",
     "log", None, "in", False),
    ("cloud_fraction_threshold", "config%cloud_fraction_threshold", "real", None, "in", False),
    ("cloud_inhom_decorr_scaling", "config%cloud_inhom_decorr_scaling", "real", None, "in", False),
    ("fsd1", "config%pdf_sampler%fsd1", "real", None, "in", False),
    ("inv_fsd_interval", "config%pdf_sampler%inv_fsd_interval", "real", None, "in", False),
    ("i_band_from_reordered_g_sw", "config%i_band_from_reordered_g_sw", "int", "(ng)", "in", False),
    ("pdf_val", "config%pdf_sampler%val", "real", "(ncdf,nfsd)", "in", False),
    ("iseed", "single_level%iseed", "int", "(ncol)", "in", False),
    ("cos_sza_col", "single_level%cos_sza", "real", "(ncol)", "in", False),
    ("cloud_fraction", "cloud%fraction", "real", "(ncol,nlev)", "in", False),
    ("cloud_fractional_std", "cloud%fractional_std", "real", "(ncol,nlev)", "in", False),
    ("cloud_overlap_param", "cloud%overlap_param", "real", "(ncol,nlev-1)", "in", False),
    ("od", None, "real", "(ng,nlev,istartcol:iendcol)", "in", False),
    ("ssa", None, "real", "(ng,nlev,istartcol:iendcol)", "in", False),
    ("g", None, "real", "(ng,nlev,istartcol:iendcol)", "in", False),
    ("od_cloud", None, "real", "(n_bands,nlev,istartcol:iendcol)", "in", False),
    ("ssa_cloud", None, "real", "(n_bands,nlev,istartcol:iendcol)", "in", False),
    ("g_cloud", None, "real", "(n_bands,nlev,istartcol:iendcol)", "in", False),
    ("albedo_direct", None, "real", "(ng,istartcol:iendcol)", "in", False),
    ("albedo_diffuse", None, "real", "(ng,istartcol:iendcol)", "in", False),
    ("incoming_sw", None, "real", "(ng,istartcol:iendcol)", "in", False),
    ("cloud_cover_sw", "flux%cloud_cover_sw", "real", "(ncol)", "inout", False),
    ("sw_dn_diffuse_surf_clear_g", "flux%sw_dn_diffuse_surf_clear_g", "real", "(ng,ncol)", "inout", False),
    ("sw_dn_direct_surf_clear_g", "flux%sw_dn_direct_surf_clear_g", "real", "(ng,ncol)", "inout", False),
    ("sw_dn_diffuse_surf_g", "flux%sw_dn_diffuse_surf_g", "real", "(ng,ncol)", "inout", False),
    ("sw_dn_direct_surf_g", "flux%sw_dn_direct_surf_g", "real", "(ng,ncol)", "inout", False),
    ("sw_up_clear", "flux%sw_up_clear", "real", "(ncol,nlev+1)", "inout", False),
    ("sw_dn_clear", "flux%sw_dn_clear", "real", "(ncol,nlev+1)", "inout", False),
    ("sw_up", "flux%sw_up", "real", "(ncol,nlev+1)", "inout", False),
    ("sw_dn", "flux%sw_dn", "real", "(ncol,nlev+1)", "inout", False),
    ("sw_dn_direct", "flux%sw_dn_direct", "real", "(ncol,nlev+1)", "inout", True),
    ("sw_dn_direct_clear", "flux%sw_dn_direct_clear", "real", "(ncol,nlev+1)", "inout", True),
]

MAPS = {"solver_mcica_gpoint_lw": LW_MAP, "solver_mcica_gpoint_sw": SW_MAP}
IMPL_SUFFIX = "_impl"
KIND_DECL = {"int": "integer(jpim)", "log": "logical", "real": "real(jprb)"}


# ---------------------------------------------------------------------------
# Loki-backed source inspection
# ---------------------------------------------------------------------------

def load_routine(path, name):
    src = Sourcefile.from_file(path, preprocess=True, frontend=Frontend.FP)
    for routine in src.all_subroutines:
        if routine.name == name:
            return routine
    raise ValueError(f"routine {name} not found in {path}")


def impl_calls(routine, impl_name):
    calls = ir.FindNodes(ir.CallStatement).visit(routine.ir)
    return [c for c in calls if str(c.name).lower() == impl_name.lower()]


# ---------------------------------------------------------------------------
# Generation
# ---------------------------------------------------------------------------

def generated_head(impl_name, mapping, wrap_groups=None, width=100):
    """Subroutine statement in house style; with `wrap_groups` (derived
    from the committed head) the committed line grouping is reproduced."""
    toks = [dummy + "," for dummy, *_ in mapping[:-1]] + \
        [mapping[-1][0] + ")"]
    if wrap_groups:
        sizes = [len(g) for g in wrap_groups]
        if sum(sizes) != len(mapping) or min(sizes) < 1:
            raise ValueError(
                f"head wrap groups cover {sum(sizes)} dummies, "
                f"map has {len(mapping)}")
        breaks = set()
        pos = 0
        for size in sizes[:-1]:
            pos += size
            breaks.add(pos)
        return pack_statement(f"subroutine {impl_name}(", toks, breaks,
                              "  ", "       & ", width)
    return pack_statement(f"subroutine {impl_name}(", toks, set(),
                          "  ", "       & ", width)


def generated_declarations(mapping, decl_groups=None):
    """Dummy declarations (4-space indent).  With `decl_groups` (per-line
    declaration tuples derived from the committed block) the committed
    statement grouping is reproduced; otherwise scalars are grouped by
    kind in map order, then arrays one per line."""
    if decl_groups:
        lines = []
        for group in decl_groups:
            if not group:
                continue
            kind, intent, optional = group[0][0], group[0][1], group[0][2]
            names = ", ".join(t[3] + (t[4] or "") for t in group)
            opt = ", optional" if optional else ""
            lines.append(f"    {kind}, intent({intent}){opt} :: {names}")
        return lines
    lines = []
    for kind in ("int", "log", "real"):
        scalars = [m for m in mapping if m[2] == kind and m[3] is None]
        if scalars:
            decl = ", ".join(dummy for dummy, *_ in scalars)
            lines.append(f"    {KIND_DECL[kind]}, intent(in) :: {decl}")
    for dummy, _, kind, dims, intent, optional in mapping:
        if dims is None:
            continue
        opt = ", optional" if optional else ""
        lines.append(f"    {KIND_DECL[kind]}, intent({intent}){opt} :: "
                     f"{dummy}{dims}")
    return lines


def split_args_top(text):
    """Split a call/head argument list on top-level commas (paren-aware)."""
    args = []
    depth = 0
    current = ""
    for ch in text:
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
        if ch == "," and depth == 0:
            args.append(current.strip())
            current = ""
        else:
            current += ch
    if current.strip():
        args.append(current.strip())
    return args


def derive_line_groups(statement_lines):
    """Wrap groups of a committed statement (head or dispatch call): the
    raw continuation lines define which arguments share a line (semantic
    grouping).  Returns a list of argument lists whose concatenation is
    the full argument sequence."""
    groups = []
    for k, raw in enumerate(statement_lines):
        stripped = raw.strip()
        if k == 0:
            m = re.match(r"(?:call|subroutine)\s+\w+\s*\((.*)$",
                         stripped, re.I | re.S)
            if not m:
                raise ValueError(f"unrecognised statement head: {stripped!r}")
            content = m.group(1)
        else:
            # continuation: leading '&' or sentineled '!$...&' dropped
            content = re.sub(r"^(&|!\$\w+&)\s*", "", stripped)
        content = content.rstrip("&").strip()
        if not content:
            continue
        args = split_args_top(content)
        if k == 0:
            groups.append(args)
        else:
            groups.append(args)
    if not groups or not groups[-1]:
        raise ValueError("empty wrap groups")
    # The final argument carries the statement's closing parenthesis;
    # strip it when unbalanced (depth-aware: a balanced trailing ')'
    # belongs to the argument itself).
    last = groups[-1][-1]
    depth = last.count("(") - last.count(")")
    while depth < 0 and last.endswith(")"):
        last = last[:-1]
        depth += 1
    groups[-1][-1] = last
    return groups


def derive_decl_groups(decl_lines):
    """Per-line declaration tuples of the committed dummy-declaration
    block (each raw line is one statement)."""
    groups = []
    for raw in decl_lines:
        tuples = parse_declarations(raw)
        if not tuples:
            raise ValueError(f"unparsable declaration line: {raw.strip()!r}")
        groups.append(tuples)
    return groups


def pack_statement(prefix, toks, breaks, indent, cont, width=100):
    """Pack `indent + prefix + token, token, ...` into continuation lines.

    Tokens carry their own separators (commas; the last token ends with
    ')'), so any break point is valid Fortran.  `breaks` is the set of
    token indices that START a new line (recorded wrap groups); an
    over-long line breaks earlier as needed.
    """
    lines = []
    cur = indent + prefix
    fresh = cur
    n = len(toks)
    for i, tok in enumerate(toks):
        sep = "" if cur.rstrip().endswith("(") else " "
        must_break = len(cur) + len(sep) + len(tok) > width and cur != fresh
        prefer_break = i in breaks and cur != fresh and i != 0
        if must_break or (prefer_break and i < n):
            lines.append(cur.rstrip() + " &")
            cur = cont + tok
        else:
            cur += sep + tok
    lines.append(cur.rstrip())
    return lines


def generated_call(impl_name, mapping, include_optionals, wrap_groups=None,
                   width=100):
    """The dispatch call statement in house style; when `wrap_groups` is
    given (derived from the committed call), the committed line grouping
    is reproduced exactly.  The optional dummy is the map's last entry, so
    dropping it shortens the final group by one."""
    args = []
    for dummy, source, _, _, _, optional in mapping:
        if optional and not include_optionals:
            continue
        args.append(source if source else dummy)
    toks = [a + "," for a in args[:-1]] + [args[-1] + ")"]
    breaks = set()
    if wrap_groups:
        sizes = [len(g) for g in wrap_groups]
        if not include_optionals:
            sizes[-1] -= sum(1 for m in mapping if m[5])
        if sum(sizes) != len(args) or any(s < 0 for s in sizes):
            raise ValueError(
                f"wrap groups cover {sum(sizes)} args, map has {len(args)}")
        pos = 0
        for size in sizes[:-1]:
            pos += size
            breaks.add(pos)
    return pack_statement(f"call {impl_name}(", toks, breaks,
                          "      ", "           & ", width)


def generate_signature(impl_name, mapping):
    """Complete preamble text (validation target): head, implicit none,
    declarations."""
    lines = generated_head(impl_name, mapping)
    lines.append("")
    lines.append("    implicit none")
    lines.append("")
    lines.extend(generated_declarations(mapping))
    lines.append("")
    return "\n".join(lines)


def generated_call_text(impl_name, mapping, include_optionals):
    args = []
    for dummy, source, _, _, _, optional in mapping:
        if optional and not include_optionals:
            continue
        args.append(source if source else dummy)
    return f"call {impl_name}({', '.join(args)})"


# ---------------------------------------------------------------------------
# Hand-text extraction and normalised comparison
# ---------------------------------------------------------------------------

def normalize(text):
    """Join continuations, drop comments, collapse whitespace."""
    joined = []
    for raw in text.splitlines():
        stripped = raw.strip()
        if not stripped or stripped.startswith("!") or stripped.startswith("#"):
            continue
        joined.append(stripped)
    text = " ".join(joined)
    text = re.sub(r"!\$\w+&", " ", text)   # sentineled continuations
    text = re.sub(r"\s*&\s*", " ", text)   # continuation ampersands
    text = re.sub(r"\s+", " ", text)
    text = re.sub(r"\(\s+", "(", text)     # Loki prints SIZE(x, 1) etc.
    text = re.sub(r"\s+\)", ")", text)
    text = re.sub(r",\s+", ",", text)
    return text.strip().lower()


def extract_hand_signature(path, impl_name):
    with open(path) as handle:
        lines = handle.read().splitlines()
    start = None
    for i, raw in enumerate(lines):
        if re.match(rf"\s*subroutine\s+{impl_name}\s*\(", raw, re.I):
            start = i
            break
    if start is None:
        raise ValueError(f"hand signature of {impl_name} not found in {path}")
    body = []
    in_use = False
    seen_implicit = False
    for raw in lines[start:]:
        stripped = raw.strip()
        if stripped.startswith("#"):
            continue
        if in_use or stripped.lower().startswith("use "):
            in_use = stripped.endswith("&")
            continue
        if re.match(r"subroutine\s+\S", stripped, re.I):
            body.append(stripped)
            continue
        if stripped.lower().startswith("implicit"):
            seen_implicit = True
            body.append(stripped)
            continue
        if seen_implicit:
            if not stripped:
                if any(b.lower().startswith(("integer", "logical", "real",
                                             "character"))
                       for b in body):
                    break  # blank line after the dummy-declaration block
                continue  # blank line between implicit and declarations
            body.append(stripped)
            continue
        body.append(stripped)
    return "\n".join(body)


def extract_hand_calls(path, impl_name):
    with open(path) as handle:
        text = handle.read()
    pattern = rf"call\s+{impl_name}\s*\((?:[^()]|\([^()]*\))*\)"
    return re.findall(pattern, text, re.I | re.S)


# ---------------------------------------------------------------------------
# Span location (generate mode): splice regions in the raw lines
# ---------------------------------------------------------------------------

def find_head_span(lines, impl_name):
    """Span (0-based inclusive) of the subroutine statement of `impl_name`."""
    start = None
    for i, raw in enumerate(lines):
        if re.match(rf"\s*subroutine\s+{impl_name}\s*\(", raw, re.I):
            start = i
            break
    if start is None:
        raise ValueError(f"head of {impl_name} not found")
    end = start
    while not lines[end].rstrip().endswith(")"):
        end += 1
        if end - start > 20:
            raise ValueError(f"unterminated head of {impl_name}")
    return (start, end)


def find_decl_span(lines, impl_name):
    """Span of the dummy-declaration block (0-based inclusive), i.e. the
    first declaration line after `implicit none` through the last one
    before the terminating blank line."""
    start = None
    for i, raw in enumerate(lines):
        if re.match(rf"\s*subroutine\s+{impl_name}\s*\(", raw, re.I):
            start = i
            break
    if start is None:
        raise ValueError(f"{impl_name} not found")
    implicit = None
    for i in range(start, min(start + 60, len(lines))):
        if lines[i].strip().lower().startswith("implicit"):
            implicit = i
            break
    if implicit is None:
        raise ValueError(f"implicit none of {impl_name} not found")
    first = None
    i = implicit + 1
    while i < len(lines):
        stripped = lines[i].strip()
        if stripped:
            first = i
            break
        i += 1
    if first is None:
        raise ValueError(f"no declarations after implicit none of {impl_name}")
    last = first
    while last + 1 < len(lines) and lines[last + 1].strip():
        last += 1
    # All collected lines must be dummy declarations.
    for k in range(first, last + 1):
        if not re.match(r"(integer\(jpim\)|logical|real\(jprb\))", lines[k].strip(), re.I):
            raise ValueError(f"unexpected non-declaration line {k + 1} in "
                             f"preamble of {impl_name}: {lines[k].strip()!r}")
    return (first, last)


def find_call_spans(lines, impl_name):
    """Spans of the dispatch call statements (0-based inclusive), tracked
    by paren depth across continuation lines."""
    spans = []
    i = 0
    n = len(lines)
    while i < n:
        if re.match(rf"\s*call\s+{impl_name}\s*\(", lines[i], re.I):
            depth = 0
            j = i
            while j < n:
                depth += lines[j].count("(") - lines[j].count(")")
                if depth <= 0:
                    break
                j += 1
            if depth != 0:
                raise ValueError(f"unbalanced call to {impl_name} at line {i + 1}")
            spans.append((i, j))
            i = j
        i += 1
    return spans


def parse_declarations(text):
    """Ordered (kind, intent, optional, name, dims) tuples from declaration
    statements; robust to the hand code's statement grouping style."""
    decls = []
    statement = None
    for raw in text.splitlines():
        stripped = raw.strip()
        if not stripped or stripped.startswith("!") or stripped.startswith("#"):
            continue
        if stripped.startswith("&"):
            stripped = stripped[1:].strip()
        statement = stripped if statement is None else statement + " " + stripped
        if statement.rstrip().endswith("&"):
            statement = statement.rstrip()[:-1].rstrip()
            continue
        m = re.match(
            r"(integer\(jpim\)|logical|real\(jprb\)),\s*intent\((in|inout|out)\)"
            r"(,\s*optional)?\s*::\s*(.+)$", statement, re.I)
        if m:
            kind, intent, optional, names = m.groups()
            for part in split_args_top(names):
                part = part.strip()
                if not part:
                    continue
                dm = re.match(r"([A-Za-z_]\w*)\s*(\(.+\))?", part)
                decls.append((kind.lower(), intent.lower(), bool(optional),
                              dm.group(1).lower(), dm.group(2) or None))
        statement = None
    return decls


def parse_head_args(text):
    m = re.search(r"subroutine\s+\w+\s*\((.+?)\)", text, re.I | re.S)
    if not m:
        return []
    return [p.strip().lower() for p in
            re.sub(r"\s*&\s*", " ", m.group(1)).split(",")]


def validate(paths):
    failures = 0
    for path in paths:
        for wrapper_name, mapping in MAPS.items():
            impl_name = wrapper_name + IMPL_SUFFIX
            try:
                routine = load_routine(path, wrapper_name)
            except ValueError:
                continue  # not this file's solver
            calls = impl_calls(routine, impl_name)
            if len(calls) != 2:
                failures += 1
                print(f"   MISMATCH {wrapper_name}: expected 2 dispatch "
                      f"calls, found {len(calls)}")
                continue
            # Drift check 1: every mapped member expression must appear at
            # the wrapper's call sites.
            call_text = normalize(" ".join(
                " ".join(str(a) for a in c.arguments) for c in calls))
            missing = [m[1] for m in mapping
                       if m[1] and normalize(m[1]) not in call_text]
            if missing:
                failures += 1
                print(f"   MISMATCH {wrapper_name}: map members absent from "
                      f"wrapper calls: {missing}")
                continue
            # Drift check 2: pass-through dummies must exist on the wrapper.
            wrapper_args = {str(a.name).lower() for a in routine.arguments}
            absent = [m[0] for m in mapping
                      if m[1] is None and m[0] not in wrapper_args]
            if absent:
                failures += 1
                print(f"   MISMATCH {wrapper_name}: pass-through dummies not "
                      f"on the wrapper: {absent}")
                continue
            # Generated signature vs hand signature (structural comparison:
            # head argument order plus ordered declaration tuples).
            gen_sig = generate_signature(impl_name, mapping)
            hand_sig = extract_hand_signature(path, impl_name)
            gen_head, hand_head = parse_head_args(gen_sig), parse_head_args(hand_sig)
            gen_decls, hand_decls = parse_declarations(gen_sig), parse_declarations(hand_sig)
            if gen_head != hand_head:
                failures += 1
                print(f"   MISMATCH {impl_name}: generated head argument "
                      "order differs from hand implementation")
                print("     generated:", gen_head)
                print("     hand:     ", hand_head)
                continue
            if gen_decls != hand_decls:
                failures += 1
                print(f"   MISMATCH {impl_name}: generated declarations "
                      "differ from hand implementation")
                for g, h in zip(gen_decls, hand_decls):
                    if g != h:
                        print("     first difference:")
                        print("       generated:", g)
                        print("       hand:     ", h)
                        break
                else:
                    print(f"     length differs: generated {len(gen_decls)} "
                          f"vs hand {len(hand_decls)}")
                continue
            # Generated dispatch calls vs hand calls.
            gen_calls = sorted(normalize(generated_call_text(impl_name, mapping, opt))
                               for opt in (True, False))
            hand_calls = sorted(normalize(c)
                                for c in extract_hand_calls(path, impl_name))
            if gen_calls != hand_calls:
                failures += 1
                print(f"   MISMATCH {wrapper_name}: generated dispatch calls "
                      "differ from hand calls")
                for g in gen_calls:
                    if g not in hand_calls:
                        print("     generated only:", g[:240])
                for h in hand_calls:
                    if h not in gen_calls:
                        print("     hand only:     ", h[:240])
                continue
            print(f"== {path.rsplit('/', 1)[1]} {wrapper_name}: generated "
                  f"signature and 2 dispatch calls match the hand "
                  f"implementation ({len(mapping)} dummies)")
    print("FLATTENER VALIDATION PASSED" if failures == 0
          else f"FLATTENER VALIDATION FAILED ({failures})")
    return 1 if failures else 0


def generate_file(path, out_path, mapping_by_wrapper):
    """Emit the flattened variant of `path`: the `_impl` head, dummy
    declarations and the wrapper's dispatch calls are regenerated from the
    scoped map; everything else (use blocks, bodies, comments, cpp) is
    preserved byte for byte.  Returns the number of replaced regions."""
    with open(path) as handle:
        lines = handle.read().splitlines()

    replacements = []  # (start, stop, new_lines, description)
    for wrapper_name, mapping in mapping_by_wrapper.items():
        impl_name = wrapper_name + IMPL_SUFFIX
        try:
            head = find_head_span(lines, impl_name)
            decls = find_decl_span(lines, impl_name)
            calls = find_call_spans(lines, impl_name)
        except ValueError:
            continue  # not this file's solver
        if len(calls) != 2:
            raise ValueError(f"{path}: expected 2 dispatch calls of "
                             f"{impl_name}, found {len(calls)}")
        # Recorded formatting: derive the committed line grouping of the
        # head, the declaration block and the dispatch calls, cross-check
        # each derivation against the scoped map, and fall back to the
        # canonical grouping on any disagreement (formatting only, never
        # semantics).
        head_groups = None
        try:
            hg = derive_line_groups(lines[head[0]:head[1] + 1])
            if [a for g in hg for a in g] == [m[0] for m in mapping]:
                head_groups = hg
        except ValueError:
            head_groups = None
        decl_groups = None
        try:
            dg = derive_decl_groups(lines[decls[0]:decls[1] + 1])
            canonical = parse_declarations(
                "\n".join(generated_declarations(mapping)))
            if [t for g in dg for t in g] == canonical:
                decl_groups = dg
        except ValueError:
            decl_groups = None
        wrap_groups = None
        try:
            groups = derive_line_groups(lines[calls[0][0]:calls[0][1] + 1])
            flat = [a for g in groups for a in g]
            map_args = [m[1] if m[1] else m[0] for m in mapping]
            groups2 = derive_line_groups(lines[calls[1][0]:calls[1][1] + 1])
            flat2 = [a for g in groups2 for a in g]
            optional_args = [m[1] if m[1] else m[0] for m in mapping
                             if m[5]]
            if flat == map_args and \
                    flat2 == [a for a in map_args if a not in optional_args]:
                wrap_groups = groups
        except ValueError:
            wrap_groups = None
        replacements.append((head[0], head[1],
                             generated_head(impl_name, mapping, head_groups),
                             f"{impl_name} head "
                             f"({'recorded' if head_groups else 'canonical'} "
                             f"wrapping)"))
        replacements.append((decls[0], decls[1],
                             generated_declarations(mapping, decl_groups),
                             f"{impl_name} declarations "
                             f"({'recorded' if decl_groups else 'canonical'} "
                             f"grouping)"))
        # Call order in the file: derivatives branch first (with the
        # optional), then no-derivatives (without).
        branches = (True, False)
        for (start, stop), include in zip(calls, branches):
            replacements.append((start, stop,
                                 generated_call(impl_name, mapping, include,
                                                wrap_groups, width=108),
                                 f"{impl_name} dispatch call "
                                 f"({'with' if include else 'without'} "
                                 f"optionals, "
                                 f"{'recorded' if wrap_groups else 'greedy'} "
                                 f"wrapping)"))

    # Apply bottom-up so earlier spans stay valid.
    replacements.sort(key=lambda r: r[0], reverse=True)
    for start, stop, new_lines, desc in replacements:
        lines[start:stop + 1] = new_lines

    with open(out_path, "w") as handle:
        handle.write("\n".join(lines) + "\n")
    return replacements


def roundtrip_check(path, out_path, mapping_by_wrapper):
    """The generated file, read back, must express exactly the map: head
    argument order and declaration tuples identical, and the dispatch
    calls normalising to the generated ones."""
    failures = 0
    with open(out_path) as handle:
        lines = handle.read().splitlines()
    for wrapper_name, mapping in mapping_by_wrapper.items():
        impl_name = wrapper_name + IMPL_SUFFIX
        try:
            head = find_head_span(lines, impl_name)
            decls = find_decl_span(lines, impl_name)
            calls = find_call_spans(lines, impl_name)
        except ValueError:
            continue  # not this file's solver
        head_text = "\n".join(lines[head[0]:head[1] + 1])
        decl_text = "\n".join(lines[decls[0]:decls[1] + 1])
        if parse_head_args(head_text) != [m[0] for m in mapping]:
            failures += 1
            print(f"   ROUNDTRIP FAILED {impl_name}: head argument order")
        expected_decls = parse_declarations(
            "\n".join(generated_declarations(mapping)))
        if parse_declarations(decl_text) != expected_decls:
            failures += 1
            print(f"   ROUNDTRIP FAILED {impl_name}: declarations")
        gen_calls = sorted(normalize("\n".join(generated_call(impl_name,
                                                              mapping, o)))
                           for o in (True, False))
        file_calls = sorted(normalize("\n".join(lines[s:e + 1]))
                            for s, e in calls)
        if gen_calls != file_calls:
            failures += 1
            print(f"   ROUNDTRIP FAILED {impl_name}: dispatch calls")
    if failures:
        print(f"ROUNDTRIP FAILED ({failures})")
        return 1
    print(f"   round-trip: generated {os.path.basename(out_path)} reads "
          "back identical to the scoped maps")
    return 0


def generate(paths, outdir):
    """Generate mode: emit flattened variants, verify round-trip and
    determinism (two runs byte-identical)."""
    import tempfile
    if not os.path.isdir(outdir):
        os.makedirs(outdir)
    failures = 0
    for path in paths:
        base = os.path.basename(path)
        out_path = os.path.join(outdir, base)
        try:
            reps = generate_file(path, out_path, MAPS)
        except ValueError as err:
            print(f"   GENERATE FAILED {path}: {err}")
            failures += 1
            continue
        changed = sum(1 for r in reps)
        print(f"== {base}: {changed} regions regenerated "
              f"({', '.join(desc for *_, desc in reps)})")
        if roundtrip_check(path, out_path, MAPS):
            failures += 1
            continue
        # Determinism: a second run must be byte-identical.
        fd, tmp = tempfile.mkstemp(suffix=".F90")
        os.close(fd)
        try:
            generate_file(path, tmp, MAPS)
            with open(out_path) as a, open(tmp) as b:
                if a.read() != b.read():
                    failures += 1
                    print("   DETERMINISM FAILED: two runs differ")
                else:
                    print("   determinism: two runs byte-identical")
        finally:
            os.unlink(tmp)
        # Generated-vs-committed agreement: with the recorded formatting
        # the variant must reproduce the committed source byte for byte.
        with open(path) as a, open(out_path) as b:
            if a.read() != b.read():
                failures += 1
                print(f"   AGREEMENT FAILED: generated variant differs "
                      f"from committed {base} (formatting drift; re-record "
                      "the grouping or fix the scoped maps)")
            else:
                print("   agreement: generated variant equals the "
                      "committed source byte for byte")
    print("GENERATION PASSED" if failures == 0
          else f"GENERATION FAILED ({failures})")
    return 1 if failures else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["validate", "generate"])
    parser.add_argument("sources", nargs="+")
    parser.add_argument("--outdir", default="generated")
    args = parser.parse_args()
    if args.mode == "validate":
        return validate(args.sources)
    return generate(args.sources, args.outdir)


if __name__ == "__main__":
    sys.exit(main())
