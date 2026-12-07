#!/usr/bin/env python3
"""M-G G1: generate the dual-dialect GPU taumol twin from the CPU source.

The committed CPU taumol unit (e.g. ifsrrtm/rrtm_taumol1.F90) is the
single source of truth for the per-element arithmetic.  This tool derives
the `_gpu` twin's executable arithmetic from it (name folding, scalar
privates, coefficient-layout index order, output permutation, recorded
term drops) and wraps it in the twin's loop-shell scaffolding, emitting
the dual-dialect (ACC + OMP + NEC) twin text.

Derivation boundary: every executable statement inside the loop shells
(the branch pre-statements and the g-point loop bodies) is DERIVED from
the CPU source at generation time.  The twin's prologue, structural
shell lines and directives are RECORDED verbatim in taumol_gpu_config.py
(M-A S5 precedent), extracted from the committed hand twin with asserted
boundaries.

Gates:
  --check   statement-sequence equality of the emitted text against the
            committed hand twin: logical statements (continuations
            joined over leading AND trailing '&', comments stripped,
            whitespace collapsed, lower-cased, value-exact literal and
            relational-operator normalisations) must be IDENTICAL in
            order and content.  No G0 absorbed classes apply: both sides
            are already in GPU form.  Statement-level identity plus the
            dg bitidentity run (C2) establishes compiled-text
            equivalence for the G2 retirement; the emitted product
            itself is byte-pinned in tools/s2s/reference/ (two-run
            determinism), so any emitter change that shifts even a byte
            is caught.  Wrapping/blank-line/case differences between the
            product and the hand twin are cosmetic and expected.
  --emit    write the generated twin.
  --inventory  signature drift check + segment census.

Usage:
  python3 tools/s2s/generate_taumol_gpu.py --emit  ifsrrtm/rrtm_taumol1.F90 out.F90
  python3 tools/s2s/generate_taumol_gpu.py --check ifsrrtm/rrtm_taumol1.F90
  python3 tools/s2s/generate_taumol_gpu.py --inventory ifsrrtm/rrtm_taumol1.F90
"""

import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from taumol_gpu_config import BAND_CONFIGS  # noqa: E402

CONT_FIX = re.compile(r"&\s*$")
LEAD_AMP = re.compile(r"^&\s*")


# ---------------------------------------------------------------------------
# Statement extraction
# ---------------------------------------------------------------------------

def strip_comment(line):
    """Drop a trailing Fortran comment (quote-aware)."""
    quote = None
    for i, ch in enumerate(line):
        if quote:
            if ch == quote:
                quote = None
        elif ch in ("'", '"'):
            quote = ch
        elif ch == "!":
            return line[:i]
    return line


def logical_statements(lines, start=0, end=None):
    """Join continuation lines in [start, end) into (first_line_no, text).

    Comments are stripped, blank lines dropped, trailing '&' removed from
    continued pieces and a leading '&' removed from continuation pieces
    (free-form style used by both the CPU sources and the twins).
    """
    end = len(lines) if end is None else end
    out = []
    buf = ""
    first = None
    for no in range(start, end):
        code = strip_comment(lines[no]).strip()
        if not code:
            continue
        piece = CONT_FIX.sub("", code).strip()
        if first is None:
            first = no + 1
            buf = piece
        else:
            buf = buf + " " + LEAD_AMP.sub("", piece)
        if not CONT_FIX.search(code):
            out.append((first, buf))
            buf = ""
            first = None
    if buf:
        out.append((first, buf))
    return out


def parse_cpu_signature(lines):
    for _, text in logical_statements(lines):
        m = re.match(r"^SUBROUTINE\s+(\w+)\s*\((.*)\)\s*$", text, re.I)
        if m:
            return m.group(1).upper(), [a.strip() for a in m.group(2).split(",") if a.strip()]
    raise SystemExit("could not parse CPU subroutine statement")


def extract_branch_bodies(lines, cfg):
    """Extract the lower/upper branch statement lists from the CPU unit.

    The CPU body is a DO JLAY / DO JLON nest with one IF block per branch
    (per the recorded branch markers).  Within each block: scalar
    pre-statements (possibly with nested IFs) followed by the g-point
    loop.  Returns {"lower": [...], "upper": [...]} as statement lists.
    """
    start_line = None
    anchor = cfg.get("cpu_loop_anchor", r"^DO\s+JLAY\s*=\s*1\s*,\s*KLEV\s*$")
    pat_anchor = re.compile(anchor, re.I)
    for fst, text in logical_statements(lines):
        if pat_anchor.match(text):
            start_line = fst - 1
            break
    if start_line is None:
        raise SystemExit("CPU layer-loop anchor not found: %r" % anchor)

    stmts = [t for _, t in logical_statements(lines, start_line)]
    branches = {}
    for key, marker in cfg["branch_markers"].items():
        pat = re.compile(marker, re.I)
        body = []
        inside = False
        depth = 0
        for text in stmts:
            if not inside:
                if pat.match(text):
                    inside = True
                    depth = 0
                continue
            if re.match(r"^IF\b.*\bTHEN\s*$", text, re.I):
                depth += 1
            elif re.match(r"^END\s*IF\s*$", text, re.I):
                if depth == 0:
                    branches[key] = body
                    inside = False
                    continue
                depth -= 1
            body.append(text)
        if inside:
            raise SystemExit("unterminated branch %s" % key)
    if set(branches) != set(cfg["branch_markers"]):
        raise SystemExit("branches not all found: %s" % sorted(branches))
    return branches


def split_ig_loop(body_stmts):
    """Split a branch body into (pre, ig_head, ig_body, post).

    `post` holds the statements after the g-point loop's ENDDO within
    the same branch (e.g. band 4's empirical CO2 weighting block,
    which the twin hoists into its own loop); earlier bands have none.
    """
    pre = []
    for i, text in enumerate(body_stmts):
        if re.match(r"^DO\s+IG\s*=\s*1\s*,\s*NG\d+\s*$", text, re.I):
            ig_body = []
            j = i + 1
            while j < len(body_stmts) and \
                    not re.match(r"^ENDDO\s*$", body_stmts[j], re.I):
                ig_body.append(body_stmts[j])
                j += 1
            if j >= len(body_stmts):
                raise SystemExit("unterminated g-point loop")
            return pre, body_stmts[i], ig_body, body_stmts[j + 1:]
        pre.append(text)
    raise SystemExit("g-point loop not found in branch body")


# ---------------------------------------------------------------------------
# Statement transformation (CPU form -> twin form)
# ---------------------------------------------------------------------------

def fold_names(text, renames):
    return re.sub(r"[A-Za-z_][A-Za-z_0-9]*",
                  lambda m: renames.get(m.group(0), m.group(0)), text)


def strip_scratch_subscript(text, scratch):
    for name in scratch:
        text = re.sub(r"\b%s\s*\(\s*(?:lay|jl\s*,\s*lay)\s*\)" % name,
                      name, text)
    return text


def swap_table_indices(text, tables):
    # CPU writes tab(ig, <index>) / tab(ig, <j>, <index>); the twin
    # moves the g-point index to the LAST position and keeps the
    # remaining indices in CPU order: tab(<index>, ig) /
    # tab(<j>, <index>, ig).  The layout header macro permutes the
    # declaration back to the g-leading storage.
    for tab in tables:
        text = re.sub(r"\b%s\s*\(\s*ig\s*,\s*([^,()]+),\s*([^,()]+)\)" % tab,
                      r"%s(\1,\2,ig)" % tab, text)
        text = re.sub(r"\b%s\s*\(\s*ig\s*,\s*([^,()]+)\)" % tab,
                      r"%s(\1,ig)" % tab, text)
    return text


def permute_outputs(text, outputs):
    for name, order in outputs.items():
        # CPU order is (g, jl, lay) — LW — or (g, iplon, i_lay) — SW;
        # the first index is the g-point expression (loop index `ig`,
        # offset form `NGS1+IG`, or a literal g-point like band 4's
        # weighting `NGS3+8`).  The recorded twin order lists the
        # tokens to emit: a token equal to one of the captured
        # trailing identifiers emits that identifier, anything else
        # (conventionally `ig`) emits the captured g expression
        # verbatim, so literal g-point writes permute correctly too.
        # The 2-index form covers SW's P_SFLUXZEN(IG,IPLON).
        def repl3(m, order=order):
            g, t1, t2 = m.group(1), m.group(2), m.group(3)
            toks = []
            for o in order:
                if o == t1:
                    toks.append(t1)
                elif o == t2:
                    toks.append(t2)
                else:
                    toks.append(g)
            return "%s(%s)" % (name, ",".join(toks))

        def repl2(m, order=order):
            g, t1 = m.group(1), m.group(2)
            toks = [t1 if o == t1 else g for o in order]
            return "%s(%s)" % (name, ",".join(toks))

        text = re.sub(r"\b%s\s*\(\s*((?:ngs\d+\+)?(?:ig|\d+))\s*,\s*"
                      r"([a-z_][a-z_0-9]*)\s*,\s*([a-z_][a-z_0-9]*)\s*\)"
                      % name, repl3, text) if len(order) == 3 else text
        text = re.sub(r"\b%s\s*\(\s*((?:ngs\d+\+)?(?:ig|\d+))\s*,\s*"
                      r"([a-z_][a-z_0-9]*)\s*\)" % name, repl2, text) \
            if len(order) == 2 else text
    return text


def apply_drop_terms(text, drop_terms):
    for _desc, pattern in drop_terms:
        new = re.sub(pattern, r"\1", text)
        if new != text:
            return new.strip()
    return text


def transform_statement(text, cfg):
    text = fold_names(text.lower(), cfg["renames"])
    text = strip_scratch_subscript(text, cfg["scratch_scalars"])
    text = swap_table_indices(text, cfg["tables_swap"])
    text = permute_outputs(text, cfg["outputs"])
    text = apply_drop_terms(text, cfg.get("drop_terms", []))
    # Recorded cosmetic micro-edits (regex, replacement) where the twin
    # spells a value-identical expression differently (e.g. band 6
    # parenthesises the coldry divisor).  Every entry needs a comment in
    # the scaffold META explaining why it is value-exact.
    for pat, rep in cfg.get("replacements", []):
        text = re.sub(pat, rep, text)
    # The twin spells `ELSEIF (...) THEN` as `ELSE IF (...) THEN`.
    text = re.sub(r"\belseif\b", "else if", text)
    # G0 bit-preserving class: MOD(x, 1.0_JPRB) == the twin's MOD1(x)
    # helper (x - AINT(x), exact for the non-negative arguments here).
    # MOD1 is a preprocessor macro defined in the twin prologue, so the
    # call site must use the macro's uppercase spelling or it slips
    # through preprocessing as an undefined external call.
    if cfg.get("mod1_names"):
        names = "|".join(cfg["mod1_names"])
        # LW twins spell the fused ratio-modulo through the MOD1 macro
        # (uppercase: it is a preprocessor macro in the twin prologue);
        # SW twins spell the value-equal inline form `x - AINT(x)`.
        mod1_repl = (r"\1 - AINT(\1)" if cfg.get("mod1_form") == "aint"
                     else r"MOD1(\1)")
        text = re.sub(r"\bmod\s*\(\s*(%s)\s*,\s*1\.0_jprb\s*\)" % names,
                      mod1_repl, text)
    # The twin spells the bare unit literal with the kind suffix; the CPU
    # form `x = 1.` is value-equal to the twin's `x = 1.0_JPRB`.
    text = re.sub(r"^([a-z0-9_]+\s*=\s*)1\.\s*$", r"\g<1>1.0_jprb", text)
    # Band-3 class: the fp-chain unit literals are spelled with the bare
    # integer `1` in the CPU (`p = fs - 1`, `fk1 = 1 - p - ...`) where
    # the twin uses 1._JPRB; the exact value converts either way.
    if cfg.get("real_one_literals"):
        text = re.sub(r"^(p)\s*=\s*(fs1?)\s*-\s*1$", r"\1 = \2 - 1._jprb", text)
        text = re.sub(r"^(fk1)\s*=\s*1\s*-\s*(.+)$", r"\1 = 1._jprb - \2", text)
    # Band-4 class: the CPU spells the weighting-block real literals
    # without a kind suffix (`*0.92`); the twin appends _JPRB.  Kind
    # suffixes already present are left alone.
    if cfg.get("suffix_real_literals"):
        text = re.sub(r"(\d+\.\d+)(?![\d_])", r"\1_jprb", text)
    # Normalise assignment spacing: the CPU spells some assignments
    # without whitespace around `=` (`JPL= 1 + ...`), the twin spaces
    # them.  Token-boundary anchored, so `>=`/`<=` are untouched; the
    # `(?!=)` guard keeps `==` (SW's I_LAYSOLFR comparisons) in one
    # piece.
    text = re.sub(r"\b([a-z0-9_]+)\s*=(?!=)\s*", r"\1 = ", text)
    return re.sub(r"\s+", " ", text).strip()


def fuse_clamps(stmts, cfg):
    """Handle the CPU ratio-clamp statements.

    LW twins (default): FUSE `x = <ratio>` + clamp into
    `x = min(<ratio>, oneminus)` (G0 bit-preserving class; both CPU
    guard forms below are fused):
      x = MIN(P_ONEMINUS, x)            and
      x = MIN(x, P_ONEMINUS)            (bands 15/16 argument order) and
      IF (x >= P_ONEMINUS) x = P_ONEMINUS

    SW twins (`clamp_rewrite` in the META): do NOT fuse — the twin
    keeps the ratio assignment and spells the clamp as its own
    statement `x = min(p_oneminus(iplon), x)`; the CPU's IF-guard form
    is rewritten in place.  `clamp_expr` records the clamp expression
    (default `oneminus`).

    `twin_ratio_form` records variables for which the product spells
    the hand twin's ratio form instead of the CPU's inverted form
    (band 7: the CPU's `1/(1 + rat*colo3/colh2o)` spelling triggers a
    reproducible nvfortran-24.5 OMP-GPU runtime corruption — dg jobs
    37540982/37541700 fail, the D variant with these statements in the
    twin's form is bit-identical to the hand twin; memcheck is clean,
    so the corruption is allocator/timing-exposed, not an OOB the
    sanitizer can attribute).  G0 had already classified the two
    spellings as an accepted equivalence deviation
    (ACCEPTED_CPU_ONLY/ACCEPTED_GPU_ONLY), and the twin's form
    preserves bit-identity with the incumbent GPU implementation — so
    no GPU-reference regeneration is needed at the G2 CMake swap.
    """
    if not cfg.get("clamp_fusion") and not cfg.get("clamp_rewrite"):
        return stmts
    twin_form = cfg.get("twin_ratio_form", {})
    clamp_expr = re.escape(cfg.get("clamp_expr", "oneminus"))
    out = []
    for s in stmts:
        m = (re.match(r"^([a-z0-9_]+)\s*=\s*min\((?:%s),\s*\1\)$" % clamp_expr, s)
             or re.match(r"^([a-z0-9_]+)\s*=\s*min\(\1,\s*(?:%s)\)$" % clamp_expr, s)
             or re.match(r"^if \(([a-z0-9_]+) >= (?:%s)\) \1\s*=\s*(?:%s)$"
                         % (clamp_expr, clamp_expr), s))
        if m:
            var = m.group(1)
            if cfg.get("clamp_rewrite"):
                # SW class: the twin keeps the clamp as its own
                # statement, min(CLAMP, x) — no fusion.
                out.append("%s = min(%s,%s)"
                           % (var, cfg.get("clamp_expr", "oneminus"), var))
                continue
            for i in range(len(out) - 1, -1, -1):
                m2 = re.match(r"^%s\s*=\s*(.+)$" % var, out[i])
                if m2 and not out[i].startswith("min("):
                    if var in twin_form:
                        out[i] = "%s = %s" % (var, twin_form[var])
                    else:
                        out[i] = "%s = min(%s,oneminus)" % (var, m2.group(1))
                    break
            else:
                raise SystemExit("clamp fusion: no assignment found for %s" % var)
            continue
        out.append(s)
    return out


def drop_statements(stmts, patterns):
    """Remove whole statements matching any recorded regex."""
    pats = [re.compile(p, re.I) for p in patterns]
    return [s for s in stmts if not any(p.match(s) for p in pats)]


def drop_blocks(stmts, patterns):
    """Remove whole IF blocks whose opening statement matches a regex.

    Depth-aware: from a matching `IF (...) THEN` to its matching
    `ENDIF`, including nested blocks.  Used for the band-3 ig-body
    tau_major chains, which the twin hoists out of the g-point loop.
    """
    pats = [re.compile(p, re.I) for p in patterns]
    out = []
    skip_depth = None
    for s in stmts:
        if skip_depth is not None:
            if re.match(r"^IF\b.*\bTHEN$", s, re.I):
                skip_depth += 1
            elif re.match(r"^END\s*IF$", s, re.I):
                if skip_depth == 0:
                    skip_depth = None
                else:
                    skip_depth -= 1
            continue
        if any(p.match(s) for p in pats) and re.match(r"^IF\b.*\bTHEN$", s, re.I):
            skip_depth = 0
            continue
        out.append(s)
    if skip_depth is not None:
        raise SystemExit("drop_blocks: unterminated block")
    return out


def reflow(text, indent, width=100, macro_names=None):
    """Wrap a logical statement at `width` with & continuations.

    `macro_names` (SW class, `reflow_macro_safe`): never break INSIDE a
    call of one of these names.  The layout header defines the
    coefficient tables as cpp macros, and nvfortran's preprocessor
    expands macros BEFORE the Fortran continuation join — a break
    inside a macro call leaks the `&` artifacts into the expanded
    argument text (`absb(ig,ind0 & &)`).  The hand twins keep every
    table call on one source line; the product must do the same.
    Breaks inside plain arithmetic parentheses stay allowed (their
    continuations are joined by the Fortran front end after cpp).
    """
    words = text.split(" ")
    cont_indent = indent + 5
    limits = [width - indent, width - cont_indent - 2]
    lines = []
    cur = ""
    li = 0
    stack = []          # open-paren stack; entry = macro name or None
    pnames = set(macro_names) if macro_names else set()

    def scan(word):
        """Update the paren stack with `word`."""
        for m in re.finditer(r"([a-z_][a-z_0-9]*)?\(", word):
            stack.append(m.group(1))
        for _ in range(word.count(")")):
            if stack:
                stack.pop()

    def in_macro():
        return any(x in pnames for x in stack)

    for w in words:
        if not cur:
            cur = w
            scan(w)
        elif len(cur) + 1 + len(w) <= limits[li] or in_macro():
            # Break banned: the next word sits inside a table-macro
            # call, so the line grows past the limit instead.
            cur += " " + w
            scan(w)
        else:
            lines.append(cur)
            cur = w
            li = 1
            scan(w)
    lines.append(cur)
    out = [" " * indent + lines[0] + (" &" if len(lines) > 1 else "")]
    for ln in lines[1:-1]:
        out.append(" " * cont_indent + "& " + ln + " &")
    if len(lines) > 1:
        out.append(" " * cont_indent + "& " + lines[-1])
    return out


# ---------------------------------------------------------------------------
# Emission
# ---------------------------------------------------------------------------

def derive_branch(body_stmts, cfg, indent, shell, midtext="", post_mode=None,
                  no_ig_head=False, headtext=""):
    """Emit one derived block: pre-statements, [recorded midtext],
    shell, g-point loop, [post-statements].

    Simple nesting (IF...THEN / ELSE IF / ELSE / END IF) inside the
    pre-statements is re-indented by two spaces per level, matching the
    twin's style.  `else_insertions` appends recorded statements (GPU
    privatization zero-inits) at the end of the recorded ELSE branch,
    just before the chain's END IF.  `drop_blocks` removes whole CPU
    IF blocks from the g-point body (the twin hoists them out as
    recorded midtext).

    Statements the CPU places after the g-point loop inside the same
    branch (band 4's empirical CO2 weighting) are the branch `post`.
    The twin never keeps them inside the derived block: they are either
    hoisted into their own loop or placed between the mixed loop's
    path-split and its closer, so both are emitted by separate
    `post_loop` / `post_inline` segments and `post_mode` must be
    "drop" here.

    `no_ig_head` suppresses the g-point loop head line: band 6's upper
    loop is ig-outer (ig/lay/jl with COLLAPSE(3)), so the loop heads
    are recorded in the preceding verbatim and only the body is
    derived.  `headtext` records verbatim lines emitted between the
    g-point head and the body (band 6's mixed-upper carries the gather
    path-split inside the g-point loop).
    """
    pre, ig_head, ig_body, post = split_ig_loop(body_stmts)
    if post and post_mode != "drop":
        raise SystemExit(
            "branch has %d post-ig statement(s) but post_mode is %r "
            "(expected 'drop'; the post is emitted by a "
            "post_inline/post_loop segment)" % (len(post), post_mode))
    ig_body = drop_blocks(ig_body, cfg.get("drop_blocks", []))
    pre = [transform_statement(t, cfg) for t in pre]
    pre = drop_statements(pre, cfg.get("drop_statements", []))
    pre = fuse_clamps(pre, cfg)
    ig_body = [transform_statement(t, cfg) for t in ig_body]
    ig_body = drop_statements(ig_body, cfg.get("drop_statements", []))
    ig_body = fuse_clamps(ig_body, cfg)
    post = [transform_statement(t, cfg) for t in post]
    post = drop_statements(post, cfg.get("drop_statements", []))
    macros = cfg.get("tables_swap") if cfg.get("reflow_macro_safe") else None
    out = []
    depth = 0
    if_stack = []
    for t in pre:
        if re.match(r"^IF\b.*\bTHEN$", t, re.I):
            out += reflow(t, indent + 2 * depth, macro_names=macros)
            depth += 1
            if_stack.append(t)
        elif re.match(r"^ELSE\s+IF\b.*\bTHEN$", t, re.I):
            depth = max(0, depth - 1)
            out += reflow(t, indent + 2 * depth, macro_names=macros)
            depth += 1
        elif re.match(r"^ELSE\b", t, re.I):
            depth = max(0, depth - 1)
            out += reflow(t, indent + 2 * depth, macro_names=macros)
            depth += 1
        elif re.match(r"^END\s*IF$", t, re.I):
            # `else_insertions` land at the END of the recorded ELSE
            # branch, just before the chain's END IF (GPU privatization
            # zero-inits follow the CPU's ELSE-body statements).
            for ins in cfg.get("else_insertions", []):
                if if_stack and re.search(ins["chain_if"], if_stack[-1], re.I):
                    for st in ins["stmts"]:
                        out += reflow(st, indent + 2 * depth, macro_names=macros)
            depth = max(0, depth - 1)
            if if_stack:
                if_stack.pop()
            out += reflow(t, indent + 2 * depth, macro_names=macros)
        else:
            out += reflow(t, indent + 2 * depth, macro_names=macros)
    if midtext:
        out.extend(midtext.split("\n"))
    out.extend(shell)
    if not no_ig_head:
        out.append(" " * indent + transform_statement(ig_head, cfg))
    if headtext:
        out.extend(headtext.split("\n"))
    for t in ig_body:
        out += reflow(t, indent + 2, macro_names=macros)
    out.append(" " * indent + "enddo")
    return out


def derive_post(stmts, cfg, indent):
    """Transform and reflow post-ig statements for a `post_loop`."""
    macros = cfg.get("tables_swap") if cfg.get("reflow_macro_safe") else None
    out = []
    for t in [transform_statement(s, cfg) for s in stmts]:
        out += reflow(t, indent, macro_names=macros)
    return out


def emit_unit(cfg, branches):
    parts = []
    for seg in cfg["segments"]:
        if seg[0] == "verbatim":
            parts.append(seg[1])
        elif seg[0] == "derived":
            _, key, indent, shell = seg[:4]
            midtext = seg[4] if len(seg) > 4 else ""
            post_mode = seg[5] if len(seg) > 5 else None
            no_ig_head = bool(seg[6]) if len(seg) > 6 else False
            headtext = seg[7] if len(seg) > 7 else ""
            drop_re = seg[8] if len(seg) > 8 else None
            # `drop_re` (SW class) removes statements from the branch
            # slice BEFORE the ig-loop split: the OMP upper variant's
            # taug construct must not re-emit the solfr detection the
            # twin carries in its own separate construct.
            body = branches[key]
            if drop_re:
                pat = re.compile(drop_re, re.I)
                body = [t for t in body if not pat.search(t)]
            # `region_replacements` (branch-keyed) adds value-exact
            # cosmetic replacements to the derived segments of ONE
            # branch only: band 8's twin parenthesises the coldry
            # divisor in its lower paths while the upper paths spell it
            # bare, so the parenthesising edit cannot be band-global.
            extra = cfg.get("region_replacements", {}).get(key)
            seg_cfg = cfg
            if extra:
                seg_cfg = dict(cfg)
                seg_cfg["replacements"] = (list(cfg.get("replacements", []))
                                           + list(extra))
            parts.append("\n".join(
                derive_branch(body, seg_cfg, indent, shell, midtext,
                              post_mode, no_ig_head, headtext)))
        elif seg[0] == "stmts":
            # SW class: a derived fragment WITHOUT a g-point loop (the
            # OMP upper variant's solfr-detection construct).  Recorded
            # head/tail lines (directives, loop heads/closers) surround
            # the picked branch statements, transformed like any other
            # derived body.
            _, key, indent, head, tail, pick_re = seg
            pat = re.compile(pick_re, re.I)
            picked = [t for t in branches[key] if pat.search(t)]
            if not picked:
                raise SystemExit("stmts segment picked nothing (branch %s)"
                                 % key)
            body = [transform_statement(t, cfg) for t in picked]
            body = drop_statements(body, cfg.get("drop_statements", []))
            body = fuse_clamps(body, cfg)
            macros = cfg.get("tables_swap") if cfg.get("reflow_macro_safe") else None
            out = []
            for t in body:
                out += reflow(t, indent, macro_names=macros)
            parts.append("\n".join([head] + out + [tail]))
        elif seg[0] == "post_inline":
            # The twin keeps the branch's post-ig statements in the
            # mixed loop but BETWEEN the recorded path-split and closer
            # blocks (shared between the GPU and gather paths), so they
            # are emitted as their own derived segment.
            _, key, indent = seg
            post = split_ig_loop(branches[key])[3]
            parts.append("\n".join(derive_post(post, cfg, indent)))
        elif seg[0] == "post_loop":
            # The twin hoists the branch's post-ig statements (band 4's
            # empirical CO2 weighting) into their own loop: recorded
            # head lines (comment, directive shells, loop heads) and
            # tail lines (loop closers) with the derived statements
            # between them.  The statements come from the same branch
            # slice the inline path uses.
            _, key, indent, head, tail = seg
            post = split_ig_loop(branches[key])[3]
            parts.append("\n".join(
                [head] + derive_post(post, cfg, indent) + [tail]))
        else:
            raise SystemExit("unknown segment kind %r" % (seg[0],))
    return "\n".join(parts) + "\n"


# ---------------------------------------------------------------------------
# Statement-equality gate
# ---------------------------------------------------------------------------

def normalized_statements(text):
    stmts = []
    for _, s in logical_statements(text.split("\n")):
        s = re.sub(r"\s+", " ", s).strip().lower()
        s = re.sub(r"\s*,\s*", ",", s)
        # Spacing around arithmetic operators and assignments is
        # cosmetic: the CPU and the hand twins disagree (e.g. the
        # band-3 twin spells `jpl= 1` in the upper loops but
        # `jpl = 1` in the lower one), so both sides are normalised.
        s = re.sub(r"\s*([+\-*/])\s*", r"\1", s)
        s = re.sub(r"\b([a-z0-9_]+)\s*=\s*", r"\1 = ", s)
        s = re.sub(r"(?<![\w.])1\.(?![\d_])", "1.0", s)
        # Whitespace just inside parentheses is cosmetic the same way
        # (the band-17 CPU spells `... P_FAC11(IPLON,I_LAY) ) + ...`,
        # the twin drops the space).  So is the space after the `if`
        # keyword (bands 20/25 spell `IF(i_lay == ...)`, the products
        # spell `if (i_lay == ...)`.
        s = re.sub(r"\(\s+", "(", s)
        s = re.sub(r"\s+\)", ")", s)
        s = re.sub(r"\bif\s*\(", "if (", s)
        # ... and assignment spacing when the left-hand side ends in a
        # close paren (band 20/25 twins spell `p_sfluxzen(iplon,ig)=...`).
        s = re.sub(r"\)\s*=(?!=)\s*", ") = ", s)
        for a, b in ((".lt.", "<"), (".gt.", ">"), (".le.", "<="), (".ge.", ">=")):
            s = re.sub(r"\.%s\." % a[1:-1], b, s)
        s = re.sub(r"\bend\s+do\b", "enddo", s)
        stmts.append(s)
    return stmts


def statement_gate(emitted, twin_path, allowances=()):
    twin_text = "\n".join(read_lines(twin_path))
    a = normalized_statements(emitted)
    b = normalized_statements(twin_text)
    allowances = [(re.compile(x, re.I), re.compile(y, re.I))
                  for x, y in allowances]
    skipped = 0
    if len(a) == len(b):
        equal = True
        for i in range(len(a)):
            if a[i] == b[i]:
                continue
            if any(pe.match(a[i]) and pt.match(b[i])
                   for pe, pt in allowances):
                skipped += 1
                continue
            equal = False
            diff_at = i
            break
        if equal:
            print("statement gate: IDENTICAL (%d statements%s)"
                  % (len(a), ", %d recorded allowance(s)" % skipped
                     if skipped else ""))
            return 0
    else:
        diff_at = None
        for i in range(min(len(a), len(b))):
            if a[i] != b[i] and not any(pe.match(a[i]) and pt.match(b[i])
                                        for pe, pt in allowances):
                diff_at = i
                break
    print("statement gate: DIFFER (%d vs %d statements)" % (len(a), len(b)))
    shown = 0
    for i in range(diff_at if diff_at is not None else 0,
                   max(len(a), len(b))):
        x = a[i] if i < len(a) else "<missing>"
        y = b[i] if i < len(b) else "<missing>"
        if x != y:
            print("  diff at statement %d:" % i)
            print("   emitted: %s" % x)
            print("   twin   : %s" % y)
            shown += 1
            if shown >= 8:
                break
    return 1


# ---------------------------------------------------------------------------
# Modes
# ---------------------------------------------------------------------------

def read_lines(path):
    with open(path) as f:
        return f.read().split("\n")


def main():
    argv = sys.argv[1:]
    if not argv or argv[0] not in ("--emit", "--check", "--inventory"):
        raise SystemExit(__doc__)
    mode = argv[0]
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    src = argv[1] if os.path.isabs(argv[1]) else os.path.join(root, argv[1])

    base = os.path.basename(src)
    m = re.match(r"(rrtm|srtm)_taumol(\d+)\.F90$", base)
    if not m:
        raise SystemExit("unexpected taumol file name: %s" % base)
    key = "%s_taumol%d" % (m.group(1), int(m.group(2)))
    if key not in BAND_CONFIGS:
        raise SystemExit("no band config for %s" % key)
    cfg = BAND_CONFIGS[key]

    lines = read_lines(src)
    _name, cpu_args = parse_cpu_signature(lines)
    if cpu_args != cfg["cpu_args"]:
        print("SIGNATURE DRIFT for %s:" % key)
        print("  config: %s" % cfg["cpu_args"])
        print("  parsed: %s" % cpu_args)
        return 1

    if mode == "--inventory":
        kinds = [s[0] for s in cfg["segments"]]
        census = ", ".join("%d %s" % (kinds.count(k), k)
                           for k in sorted(set(kinds)))
        print("%s: signature OK (%d args); %d segments (%s)"
              % (key, len(cpu_args), len(kinds), census))
        for seg in cfg["segments"]:
            if seg[0] == "derived":
                print("  derived %-5s indent=%d shell=%d line(s)"
                      % (seg[1], seg[2], len(seg[3])))
        return 0

    branches = extract_branch_bodies(lines, cfg)
    emitted = emit_unit(cfg, branches)

    if mode == "--emit":
        with open(argv[2], "w") as f:
            f.write(emitted)
        print("wrote %s" % argv[2])
        return 0

    return statement_gate(emitted, os.path.join(root, cfg["twin_file"]),
                          cfg.get("gate_allowances", ()))


if __name__ == "__main__":
    sys.exit(main())
