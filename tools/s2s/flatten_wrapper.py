#!/usr/bin/env python3
"""Wrapper flattener for the mcica g-point solvers (M4, S2S demonstrator).

Generates the explicit-shape `_impl` interface of a derived-type entry
wrapper -- the subroutine head and declarations, plus the wrapper's
dispatch calls -- and validates the generated text against the
hand-written implementation in the same source file.

What is derived mechanically (Loki): argument order and member expressions
come from the wrapper's actual call sites; wrapper dummies passed through
are checked against the wrapper signature.  The irreducible flattening
decisions -- dummy renames that avoid clashes (config%n_g_lw -> ng) and the
reordering of assumed-shape extents into (ncol, nlev)-style templates --
are recorded in the scoped per-solver maps below, mirroring the decisions
recorded in the hand implementations.  The normalised diff against the
hand text is the gate: any drift between wrapper, map and implementation
fails.

Body rewriting (member references inside the implementation body) is out of
scope here: directives live outside Loki's IR (ECRAD_GPU_PORTING.md
section 3) and the hand impl bodies carry hand-tuned kernels.  This tool
covers the interface -- the part S2S can own at development time.

Usage (requires the Loki environment, `source loki-activate`):
    python3 tools/s2s/flatten_wrapper.py validate \
        radiation/radiation_mcica_gpoint_lw.F90 \
        radiation/radiation_mcica_gpoint_sw.F90
"""

import argparse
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

def generate_signature(impl_name, mapping):
    head_args = ", ".join(dummy for dummy, *_ in mapping)
    lines = [f"  subroutine {impl_name}({head_args})", "", "    implicit none", ""]
    for kind in ("int", "log", "real"):
        scalars = [m for m in mapping if m[2] == kind and m[3] is None]
        if scalars:
            decl = ", ".join(dummy for dummy, *_ in scalars)
            lines.append(f"    {KIND_DECL[kind]}, intent(in) :: {decl}")
    for dummy, _, kind, dims, intent, optional in mapping:
        if dims is None:
            continue
        opt = ", optional" if optional else ""
        lines.append(f"    {KIND_DECL[kind]}, intent({intent}){opt} :: {dummy}{dims}")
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
            for part in names.split(","):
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["validate"])
    parser.add_argument("sources", nargs="+")
    args = parser.parse_args()
    return validate(args.sources)


if __name__ == "__main__":
    sys.exit(main())
