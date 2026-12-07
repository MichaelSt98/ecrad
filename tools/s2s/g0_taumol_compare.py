#!/usr/bin/env python3
"""G0 probe: per-element arithmetic comparison of the taumol band twins
(CPU source vs `_gpu` family).

For every band pair (rrtm_taumolN.F90 / rrtm_taumolN_gpu.F90,
srtm_taumolN.F90 / srtm_taumolN_gpu.F90) the assignment statements are
extracted (joined over continuations, comments stripped) and normalised
to a sorted token-multiset key:

  - lower-cased; a name is folded onto the counterpart's spelling when
    a dummy-prefix strip (p_/k_/w_ and bare p/k/z) lands on a name the
    counterpart itself uses (taug/fracs output renames, jlay/jlon/iplon
    index renames applied on top);
  - loop/column index tokens dropped, single-operand groups spliced
    (absorbs whole-array vs per-element statement forms and the
    recorded g-point-leading coefficient access permutations of
    include/rrtm_gpu_coefficient_layout.h); redundant outermost
    parentheses stripped;
  - the GPU clamp fusion (`min(a/b, c)`) is reproduced on the CPU side
    by a peephole, and the GPU `MOD1(x)` helper is canonically rewritten
    to `MOD(x, 1.0)` (bit-equal: x - AINT(x), exact *1.0 and /1.0);
  - the key is an ORDERED token sequence: operand order in flat
    addition/multiplication chains and division operands must
    correspond between the twins (IEEE +- and * are commutative but not
    associative, so ordering is what carries rounding).

The per-band verdict compares the ordered sequence of unique statements
(first-appearance order, so the GPU mixed-range loop's repetition of the
low/high arithmetic deduplicates).  Unmatched GPU-side statements are
split into recorded restructuring scaffolding (laytrop bounds, ixlow/
ixhigh/ixc gather lists, icl/ich g-point counters) and ARITHMETIC
deviations; unmatched CPU-side statements are always reported.  Both
are printed with their original statement text for direct adjudication.

Usage: python3 tools/s2s/g0_taumol_compare.py [ifsrrtm-dir]
"""

import os
import re
import sys

CONT_FIX = re.compile(r"&\s*$")
TOKEN = re.compile(r"[A-Za-z_][A-Za-z_0-9]*|\d+\.?\d*|[()+\-*/,:=]")
STMT_SKIP = re.compile(
    r"^(subroutine|end|use|implicit|integer|real|logical|do\b|enddo|"
    r"end do|if\b|endif|end if|else|elseif|else if|select|case\b|"
    r"where\b|exit\b|cycle\b|type\b|contains|interface|module\b|"
    r"associate\b|call\b|data\b|namelist\b|equivalence\b)", re.I)
RENAMES = {"tau": "taug", "pfrac": "fracs",
           "jlay": "lay", "jlon": "jl", "iplon": "jl"}
# loop/column/g-point indices and section bounds: spelling and order
# carry no arithmetic
INDEX_TOKENS = {"ig", "lay", "jl", "ig_sw", "kidia", "kfdia", "jc"}
# recorded GPU restructuring scaffolding (loop organisation, not
# arithmetic): bounds folding, gather lists, layer bookkeeping
SCAFFOLD = {"llaytrop_min", "llaytrop_max", "laytrop_min", "laytrop_max",
            "laytrop", "ixlow", "ixhigh", "ixc", "ixc0", "ixp",
            "ixindlow", "ixindhigh", "i_nlayers", "i_lay", "i_lay_next",
            "compute_laytrop_min_max", "icl", "ich",
            # intrinsics that may appear in scaffold-only statements
            "min", "max", "mod", "aint", "int",
            "fac000", "fac100", "fac200", "fac010", "fac110", "fac210",
            "fac001", "fac101", "fac201", "fac011", "fac111"}

# Band 7's recorded deviation (G0 probe, 2026-12-03): the CPU computes
# the water-vapour interpolation fraction as 1/(1 + (rat/h2o)*o3) — the
# division form is present but COMMENTED OUT in the CPU source — while
# the hand `_gpu` family uses colh2o/speccomb with
# speccomb = colh2o + rat*colo3 (four sites: specparm, specparm1,
# specparm_mco2, specparm_planck; the CPU's speccomb_mco2/planck
# statements are unused dead stores).  Mathematically equal, ulp-level
# different rounding.  M-G deriving the `_gpu` family from the CPU will
# switch the GPU path to the CPU form: a Tier-2 revalidation.
ACCEPTED_CPU_ONLY = {
    "rrtm_taumol7": (
        "specparm = min ( 1 / ( 1 + rat_h2oo3 / colh2o * colo3 ) ,"
        " oneminus )",
        "specparm1 = min ( 1 / ( 1 + rat_h2oo3_1 / colh2o * colo3 ) ,"
        " oneminus )",
        "specparm_mco2 = min ( 1 / ( 1 + refrat_m_a / colh2o * colo3 ) ,"
        " oneminus )",
        "specparm_planck = min ( 1 /"
        " ( 1 + refrat_planck_a / colh2o * colo3 ) , oneminus )",
    ),
}
ACCEPTED_GPU_ONLY = {
    "rrtm_taumol7": (
        "specparm = min ( colh2o / speccomb , oneminus )",
        "specparm1 = min ( colh2o / speccomb1 , oneminus )",
        "speccomb_mco2 = colh2o + refrat_m_a * colo3",
        "specparm_mco2 = min ( colh2o / speccomb_mco2 , oneminus )",
        "speccomb_planck = colh2o + refrat_planck_a * colo3",
        "specparm_planck = min ( colh2o / speccomb_planck , oneminus )",
    ),
}
CLAMP = re.compile(r"^([a-z_][a-z_0-9]*)(\([^()]*\))?\s*=\s*min\s*\(\s*"
                   r"([a-z_][a-z_0-9]*(\([^()]*\))?)\s*,\s*"
                   r"([a-z_][a-z_0-9]*(\([^()]*\))?)\s*\)$", re.I)
IF_CLAMP = re.compile(
    r"^if\s*\(\s*([a-z_][a-z_0-9]*(\([^()]*\))?)\s*(>=|>|<=|<)\s*"
    r"([a-z_][a-z_0-9]*(\([^()]*\))?)\s*\)\s*"
    r"([a-z_][a-z_0-9]*(\([^()]*\))?)\s*=\s*"
    r"([a-z_][a-z_0-9]*(\([^()]*\))?)\s*$", re.I)
ASSIGN = re.compile(r"^([a-z_][a-z_0-9]*)(\([^()]*\))?\s*=\s*(.+)$",
                    re.I | re.S)


def read_statements(path):
    """Assignment statements of a file, joined over continuations,
    trailing comments stripped."""
    with open(path) as handle:
        raw = handle.read().splitlines()
    stmts = []
    pending = None
    for line in raw:
        stripped = line.strip()
        if pending is not None:
            stripped = stripped.split("!", 1)[0].strip()
            if not stripped:
                continue
            pending = pending + " " + stripped
            if CONT_FIX.search(stripped):
                continue
            stmts.append(pending)
            pending = None
            continue
        if not stripped or stripped.startswith("!") \
                or stripped.startswith("#"):
            continue
        stripped = stripped.split("!", 1)[0].strip()
        if not stripped:
            continue
        if CONT_FIX.search(stripped):
            pending = CONT_FIX.sub("", stripped).strip()
            continue
        stmts.append(stripped)
    if pending is not None:
        stmts.append(pending)
    # continuation markers are pure syntax: drop them everywhere so the
    # joined statements are clean expression text
    return [s.replace("&", " ") for s in stmts
            if "=" in s and "//" not in s.split("=")[0]
            and (not STMT_SKIP.match(s) or IF_CLAMP.match(s))]


def _fold(tok, other_names):
    """Fold a name onto the counterpart's spelling: dummy prefix strips
    (p_/k_/w_/z_ with underscore, then bare p/k/z) landing on a name
    the counterpart uses in its own statements; every candidate is
    rename-mapped; a name the counterpart does not use is kept."""
    for cand in (tok[2:] if tok[:2] in ("p_", "k_", "w_", "z_") else None,
                 tok[1:] if tok and tok[0] in ("p", "k", "z")
                 and tok[1:2] != "_" else None,
                 tok):
        if not cand:
            continue
        cand = RENAMES.get(cand, cand)
        if cand in other_names:
            return cand
    return RENAMES.get(tok, tok)


def fuse_clamps(stmts):
    """Peephole reproducing the GPU family's clamp fusion on the CPU
    side.  Both clamp spellings are recognised (operands may carry a
    single index tuple):
      `X = min(K, X)` (either order) and `IF (X >= K) X = K`.
    Each is merged into the nearest preceding assignment `X = expr`,
    which becomes `X = min(expr, K)`.  Value- and bit-preserving: both
    are selections, the clamped expression is evaluated identically."""
    out = []
    for s in stmts:
        k = None
        lhs = None
        m = CLAMP.match(s)
        if m:
            lhs = m.group(1)
            a = m.group(3)
            b = m.group(5)
            if _same_ref(a, lhs):
                k = b
            elif _same_ref(b, lhs):
                k = a
        else:
            m = IF_CLAMP.match(s)
            if m and m.group(3) in (">=", ">") \
                    and _same_ref(m.group(1), m.group(6)) \
                    and _same_ref(m.group(4), m.group(8)):
                # IF (X >= K) X = K  ==  X = min(K, X)
                lhs = m.group(1)
                k = m.group(4)
        if k is not None:
            for j in range(len(out) - 1, -1, -1):
                pm = ASSIGN.match(out[j])
                if pm and _same_ref(pm.group(1), lhs):
                    out[j] = "%s = min(%s, %s)" % (pm.group(1),
                                                   pm.group(3), k)
                    break
            else:
                out.append(s)  # unpaired clamp stays visible
            continue
        out.append(s)
    return out


def _same_ref(a, b):
    """Same lvalue/operand ignoring case."""
    return a.lower() == b.lower()


def _strip_sections(tokens):
    """Drop g-point vector-section bounds (`1:ng4` and friends): the
    section is the whole-array vs per-element form of the same
    arithmetic."""
    out = []
    i = 0
    n = len(tokens)
    while i < n:
        if i + 2 < n and tokens[i + 1] == ":" \
                and re.match(r"^ng\d+$", tokens[i + 2]):
            i += 3
            continue
        if i + 1 < n and tokens[i] == ":" \
                and re.match(r"^ng\d+$", tokens[i + 1]):
            i += 2
            continue
        out.append(tokens[i])
        i += 1
    return out


def drop_dead_stores(stmts):
    """Remove assignments whose left-hand-side root name never appears
    in any right-hand side (e.g. the CPU's unused Z_FMN2OMF).  Dead
    stores carry no arithmetic; two passes handle simple chains."""
    for _pass in range(2):
        rhs_names = set()
        for s in stmts:
            m = ASSIGN.match(s)
            if m:
                text = s.lower()
                pos = text.find("=", 1)
                rhs_names.update(re.findall(r"[a-z_][a-z_0-9]*",
                                            text[pos + 1:]))
        kept = []
        for s in stmts:
            m = ASSIGN.match(s)
            if m and m.group(1).lower() not in rhs_names:
                continue
            kept.append(s)
        if len(kept) == len(stmts):
            break
        stmts = kept
    return stmts


def _drop_index_tokens(tokens):
    out = []
    for tok in _strip_sections(tokens):
        if tok in INDEX_TOKENS or tok == ":":
            continue
        if tok == "," and (not out or out[-1] in ("(", ",")):
            continue
        out.append(tok)
    while out and out[-1] == ",":
        out.pop()
    return out


def _simplify(tokens):
    """Stack-based group simplification: drop index tokens; splice
    groups that reduce to a single token (kills redundant parentheses
    and the recorded coefficient-layout index permutations); keep the
    parentheses of multi-token groups (association is arithmetic)."""
    stack = [[]]
    for tok in tokens:
        if tok == "(":
            stack.append([])
        elif tok == ")":
            group = _drop_index_tokens(stack.pop())
            if len(group) == 1:
                stack[-1].append(group[0])
            elif group:
                stack[-1].extend(["("] + group + [")"])
        elif tok == ",":
            if stack[-1]:
                stack[-1].append(tok)
        else:
            stack[-1].append(tok)
    return _drop_index_tokens(stack[0])


def normalize(stmt, other_names):
    """Normalised statement key: ORDERED token sequence (order is
    arithmetic: flat addition/multiplication chains and division
    operands must correspond between the twins)."""
    text = stmt.lower()
    # GPU helper MOD1(x) is x - AINT(x), bit-equal to MOD(x, 1.0)
    # (division and multiplication by 1.0 are exact, AINT truncates)
    text = re.sub(r"\bmod1\s*\(([^()]*)\)", r"mod(\1, 1.0)", text)
    text = re.sub(r"\b([a-z_][a-z_0-9]*)\s*-\s*aint\s*\(\s*\1\s*\)",
                  r"mod(\1, 1.0)", text)
    # the aerosol term is a provable no-op in ecrad: the interface
    # zero-initialises ZTAUAERL before the taumol calls (ecrad handles
    # aerosols in its own optics), so `+ tauaerl(...)` adds +0.0 and
    # the term is deleted; an emptied right-hand side becomes 0.0
    text = re.sub(r"\+?\s*[\w]*tauaerl\w*(\([^()]*\))?", " ", text)
    text = re.sub(r"^(\w+(\([^()]*\))?\s*=\s*)\s*$", r"\1 0.0", text)
    # kind suffixes on literals
    text = re.sub(r"\b(\d+(?:\.\d*)?)_jpr[bm]\b", r"\1", text)
    text = text.replace("!$", " ")
    tokens = [_fold(t, other_names) for t in TOKEN.findall(text)]
    # canonical numeric literals: 8. / 8.0 / 8 all fold to 8 (real-vs-
    # integer literal form is not an arithmetic-order question)
    tokens = [re.sub(r"\.0$", "", re.sub(r"\.$", "", t))
              if re.match(r"^\d+\.?\d*$", t) else t for t in tokens]
    seq = _simplify(tokens)
    # strip redundant parentheses wrapping the whole right-hand side
    eq = seq.index("=") if "=" in seq else -1
    if eq >= 0 and eq + 1 < len(seq) - 1 and seq[eq + 1] == "(":
        depth = 0
        close = -1
        for i in range(eq + 1, len(seq)):
            if seq[i] == "(":
                depth += 1
            elif seq[i] == ")":
                depth -= 1
                if depth == 0:
                    close = i
                    break
        if close == len(seq) - 1:
            seq = seq[:eq + 1] + seq[eq + 2:close]
    return " ".join(seq)


def _names(stmts):
    """Identifier set over the statement text only (no comment noise)."""
    names = set()
    for s in stmts:
        names.update(re.findall(r"[A-Za-z_][A-Za-z_0-9]*", s.lower()))
    return names


def keyed(stmts, other_names):
    """Ordered unique (key, first original statement) pairs."""
    pairs = []
    seen = set()
    for s in stmts:
        k = normalize(s, other_names)
        if k not in seen:
            seen.add(k)
            pairs.append((k, s))
    return pairs


def _is_scaffold(key):
    names = set(re.findall(r"[a-z_][a-z_0-9]*", key))
    if names <= SCAFFOLD:
        return True
    # the interpolation-weight temporaries the GPU family zeroes for
    # its mixed-range gather (fac000..fac221); their real computation
    # statements involve other names and stay arithmetic
    return bool(names) and all(re.match(r"^fac[0-2][0-9][0-9]$", n)
                               for n in names)


def compare_band(cpu_path, gpu_path, stem=None):
    cpu_stmts = drop_dead_stores(fuse_clamps(read_statements(cpu_path)))
    gpu_stmts = drop_dead_stores(fuse_clamps(read_statements(gpu_path)))
    cpu_pairs = keyed(cpu_stmts, _names(gpu_stmts))
    gpu_pairs = keyed(gpu_stmts, _names(cpu_stmts))
    cpu_u = [k for k, _ in cpu_pairs]
    gpu_u = [k for k, _ in gpu_pairs]
    if cpu_u == gpu_u:
        return "SEQUENCE-EQUAL", [], [], []
    cpu_map = dict(cpu_pairs)
    gpu_map = dict(gpu_pairs)
    gpu_set = set(gpu_u)
    cpu_set = set(cpu_u)
    accepted_cpu = set(ACCEPTED_CPU_ONLY.get(stem, ()))
    accepted_gpu = set(ACCEPTED_GPU_ONLY.get(stem, ()))
    missing_gpu = [(k, cpu_map[k]) for k in cpu_u if k not in gpu_set]
    missing_cpu = [(k, gpu_map[k]) for k in gpu_u if k not in cpu_set]
    accepted = [p for p in missing_gpu if p[0] in accepted_cpu] + \
        [p for p in missing_cpu if p[0] in accepted_gpu]
    missing_gpu = [p for p in missing_gpu if p[0] not in accepted_cpu]
    missing_cpu = [p for p in missing_cpu if p[0] not in accepted_gpu]
    arith = [p for p in missing_cpu if not _is_scaffold(p[0])]
    scaffold = [p for p in missing_cpu if _is_scaffold(p[0])]
    cpu_scaffold = [p for p in missing_gpu if _is_scaffold(p[0])]
    arith_cpu = [p for p in missing_gpu if not _is_scaffold(p[0])]
    if not arith and not arith_cpu:
        if accepted:
            return "RECORDED-DEVIATION (accepted set)", [], [], \
                scaffold + cpu_scaffold
        return "CPU-SUBSET (scaffold extras only)", [], [], \
            scaffold + cpu_scaffold
    return "DIFFER", arith_cpu, arith, scaffold


def main():
    src = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
        os.path.dirname(os.path.abspath(__file__)), "..", "..", "ifsrrtm")
    src = os.path.abspath(src)
    bands = ["rrtm_taumol%d" % n for n in range(1, 17)]
    bands += ["srtm_taumol%d" % n for n in range(16, 30)]
    failures = 0
    for stem in bands:
        cpu_path = os.path.join(src, stem + ".F90")
        gpu_path = os.path.join(src, stem + "_gpu.F90")
        if not os.path.exists(cpu_path):
            print("%-18s MISSING CPU SOURCE" % stem)
            failures += 1
            continue
        if not os.path.exists(gpu_path):
            # Hand twin retired at the M-G close-out: the GPU builds
            # compile the generated product pinned byte-exact in
            # tools/s2s/reference/.  Its statement equality with the CPU
            # source was proven at the rollout; its byte-frozen form is
            # re-checked at every Tier 0 by the generation gate.  There is
            # no raw hand text left to compare against.
            print("%-18s TWIN RETIRED (pinned generated product)" % stem)
            continue
        verdict, missing_gpu, arith, scaffold = \
            compare_band(cpu_path, gpu_path, stem)
        note = ""
        if scaffold:
            note = " (+%d scaffold)" % len(scaffold)
        print("%-18s %-32s%s" % (stem, verdict, note))
        if verdict not in ("SEQUENCE-EQUAL",
                           "CPU-SUBSET (scaffold extras only)",
                           "RECORDED-DEVIATION (accepted set)"):
            failures += 1
            for _k, s in missing_gpu[:4]:
                print("    cpu-only: %s" % s[:250])
            for _k, s in arith[:4]:
                print("    gpu-arith: %s" % s[:250])
            if verdict == "DIFFER" and scaffold:
                print("    (%d scaffold statements, not listed)"
                      % len(scaffold))
    print("G0 compare: %s (%d/%d bands clean)"
          % ("FAILED" if failures else "PASSED",
             len(bands) - failures, len(bands)))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
