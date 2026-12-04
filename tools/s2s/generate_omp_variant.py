#!/usr/bin/env python3
"""Generate the OpenMP-GPU variant of a unified dual-backend source.

The unified sources pair every OpenACC construct with a hand-written
OpenMP counterpart.  Most counterparts live in *simple* guard regions

    #if defined(_OPENACC)
        !$ACC ...               (one complete construct, continuations ok)
    #elif defined(OMPGPU)
        !$OMP ...               (one single-line construct)
    #endif

and are reproduced by the table-driven translation of the ACC construct
(tools/s2s/translate_directives.py).  The remaining sites deviate in the
recorded ways (extra privates, per-compiler launch tuning, the amdflang
data wrapper, structural ENDs); their OpenMP-side source slices are
recorded in omp_variant_config.py, keyed by ACC construct signature plus
occurrence index.

Modes
-----
  generate     (default) in-place variant: replace the OpenMP side of every
               site -- simple sites from the translation, config sites from
               the recorded slices.  Before retirement the output equals
               the input byte for byte (the config fully regenerates the
               hand text -- the M-A precondition); on a retired source
               (OpenMP side stripped, the committed state since M-A) it is
               a no-op, since the OpenMP side no longer lives in the file.
  resolve      backend-resolved product for the OpenMP GPU build: at every
               site emit the OpenMP text unconditionally (ACC branch and
               backend scaffolding dropped, compiler-conditional tuning
               kept as cpp).  On a retired source the OpenMP text is
               reconstructed entirely from the translation (simple sites)
               plus the recorded config slices; this is the text the OMP
               build compiles, and it must equal the pre-retirement
               product byte for byte (the committed references in
               tools/s2s/reference/ pin it).
  strip        emit the source with the entire OpenMP side removed (the
               retirement commit applies this to the committed sources).
  inventory    print every site: extent, kind, config verdict, pairing.

Backend-variant models (cfg.MODEL)
----------------------------------
  retired      the unified dual-backend McICA sources; the modes above
               apply as described.
  derived      sources that never carried hand OpenMP text (M-B
               Tripleclouds family).  resolve translates every ACC
               construct in place (hard error outside the recorded
               vocabulary), keeps pure _OPENACC guard regions
               unconditionally as the device path (nested regions
               included) and drops their host #else branches;
               unconditional OpenMP hints in the committed source pass
               through.  Per-construct overrides come from
               cfg.DERIVED_CONFIG.  generate/strip/check/scaffold-config
               are retired-model operations and refuse derived sources;
               --inventory is the derived census.

Validation (--check with generate; built into the other modes)
  - every OpenACC construct belongs to exactly one site; every OpenMP
    construct lies inside a site (complete coverage, nothing stray);
  - every site is either simple (the translation derives its OpenMP
    side) or config-mapped with a matching ACC signature (drift is a
    hard error, never a silent remap);
  - per-site pairing of the region's ACC constructs against the OpenMP
    constructs -- the source side while the hand text exists, the
    recorded config slices after retirement -- has zero MISMATCH
    verdicts;
  - generate: the diff against the input is confined to site spans and
    regeneration is idempotent; while the hand text exists the output
    must additionally equal the input byte for byte.

Usage:
    python3 tools/s2s/generate_omp_variant.py [--check] in.F90 out.F90
    python3 tools/s2s/generate_omp_variant.py --resolve  in.F90 out.F90
    python3 tools/s2s/generate_omp_variant.py --strip    in.F90 out.F90
    python3 tools/s2s/generate_omp_variant.py --inventory in.F90
"""

import argparse
import difflib
import io
import contextlib
import os
import re
import sys
import tempfile

import translate_directives as td
import omp_variant_config as cfg

CPP_IF_OPENACC = re.compile(r"^#\s*if\s+defined\(_OPENACC\)\s*$", re.I)
CPP_ELIF_OMPGPU = re.compile(r"^#\s*elif\s+defined\(OMPGPU\)\s*$", re.I)
CPP_ENDIF = re.compile(r"^#\s*endif\b.*$", re.I)
CPP_IF_ANY = re.compile(r"^#\s*(?:if|ifdef|ifndef)\b", re.I)
CPP_ELSE = re.compile(r"^#\s*else\b.*$", re.I)

ACC_LINE = re.compile(r"^!\$\s*acc(?:\b|&)", re.I)
OMP_LINE = re.compile(r"^!\$\s*omp(?:\b|&)", re.I)

END_HEAD = "END TARGET TEAMS DISTRIBUTE PARALLEL DO"


def is_blank(line):
    return not line.strip()


def is_omp_directive(line):
    return bool(OMP_LINE.match(line.strip()))


def is_acc_directive(line):
    return bool(ACC_LINE.match(line.strip()))


def match_region(lines, start):
    """Extent of the `#if defined(_OPENACC)` region starting at `start`.

    Returns (end_index, elif_index): end is the line of the region's
    closing #endif, elif the line of the depth-1 `#elif defined(OMPGPU)`
    (or None).  Nesting of inner cpp conditionals is tracked.
    """
    depth = 1
    elif_idx = None
    saw_else = False
    j = start + 1
    while j < len(lines) and depth > 0:
        stripped = lines[j].strip()
        if CPP_IF_ANY.match(stripped):
            depth += 1
        elif CPP_ENDIF.match(stripped):
            depth -= 1
            if depth == 0:
                break
        elif depth == 1 and CPP_ELSE.match(stripped):
            saw_else = True
        elif (depth == 1 and elif_idx is None and not saw_else
              and CPP_ELIF_OMPGPU.match(stripped)):
            elif_idx = j
        j += 1
    if depth != 0:
        raise ValueError("unbalanced #if defined(_OPENACC) at line %d"
                         % (start + 1))
    return j, elif_idx


def expand_block(lines, inner_lo, inner_hi):
    """Expand a directive-line span to the full cpp block around it.

    Walks out from the directive lines to the enclosing #if/#endif pair,
    INCLUDING the guard lines, and trims blank lines at the edges so a
    recorded slice is exactly the block.
    """
    lo = inner_lo
    depth = 0
    while lo > 0:
        stripped = lines[lo - 1].strip()
        if CPP_ENDIF.match(stripped):
            depth += 1
            lo -= 1
            continue
        if CPP_IF_ANY.match(stripped):
            if depth == 0:
                lo -= 1  # the block opener; include it
                break
            depth -= 1
            lo -= 1
            continue
        if depth == 0 and not is_blank(lines[lo - 1]):
            break  # code or another directive: not part of this block
        lo -= 1
    hi = inner_hi
    depth = 0
    while hi < len(lines) - 1:
        stripped = lines[hi + 1].strip()
        if CPP_IF_ANY.match(stripped):
            depth += 1
            hi += 1
            continue
        if CPP_ENDIF.match(stripped):
            if depth == 0:
                hi += 1  # the block closer; include it
                break
            depth -= 1
            hi += 1
            continue
        if depth == 0 and not is_blank(lines[hi + 1]):
            break
        hi += 1
    while lo <= hi and is_blank(lines[lo]):
        lo += 1
    while hi >= lo and is_blank(lines[hi]):
        hi -= 1
    return lo, hi


class Site(object):
    """One backend-dispatch site: an `#if defined(_OPENACC)` region plus
    any following OpenMP-only cpp blocks (appendage) and the trailing END
    block (ends) that closes the OMP form of the construct."""

    def __init__(self, lines, region_start, region_end, elif_idx,
                 omp_constructs, next_acc_line):
        self.region = (region_start, region_end)
        self.elif_idx = elif_idx
        acc_hi = (elif_idx - 1) if elif_idx is not None else (region_end - 1)
        self.acc_span = (region_start + 1, acc_hi)
        for k in range(region_start + 1, acc_hi + 1):
            stripped = lines[k].strip()
            if stripped and not is_acc_directive(stripped) \
                    and not stripped.startswith("!"):
                raise ValueError(
                    "non-directive code %r in ACC branch at line %d"
                    % (stripped, k + 1))
        self.omp_span = None
        if elif_idx is not None:
            omp_lo = omp_hi = None
            for k in range(elif_idx + 1, region_end):
                if is_omp_directive(lines[k]):
                    if omp_lo is None:
                        omp_lo = k
                    omp_hi = k
                elif not is_blank(lines[k]) \
                        and not lines[k].strip().startswith("#"):
                    raise ValueError(
                        "non-directive code %r in OMP branch at line %d"
                        % (lines[k].strip(), k + 1))
            if omp_lo is not None:
                self.omp_span = (omp_lo, omp_hi)
        # Appendage: following cpp blocks holding only OMP directives.
        j = region_end + 1
        last_omp = None
        while j < len(lines):
            stripped = lines[j].strip()
            if CPP_IF_OPENACC.match(stripped):
                break
            if is_blank(stripped) or stripped.startswith("#"):
                j += 1
                continue
            if is_omp_directive(stripped):
                last_omp = j
                j += 1
                continue
            break
        self.appendage = (region_end + 1, j - 1) if last_omp is not None \
            else None
        if self.appendage is not None:
            lo, hi = self.appendage
            while lo <= hi and is_blank(lines[lo]):
                lo += 1
            while hi >= lo and is_blank(lines[hi]):
                hi -= 1
            self.appendage = (lo, hi)
        # Trailing END block for combined parallel-loop constructs.
        self.ends = None
        if self._first_acc_head(lines) == "PARALLEL LOOP":
            search_from = (self.appendage or self.region)[1] + 1
            self.ends = self._find_end_block(lines, search_from,
                                             next_acc_line, omp_constructs)
        self.site_end = (self.ends or self.appendage or self.region)[1]
        self.key = None
        self.entry = None
        self.kind = None
        self.verdicts = None
        self.site_acc = []
        self.acc_canonical = []

    def _first_acc_head(self, lines):
        for k in range(self.acc_span[0], self.acc_span[1] + 1):
            m = re.match(r"^!\$\s*acc\s+(\w+)", lines[k].strip(), re.I)
            if m:
                head = m.group(1).upper()
                if head == "ENTER":
                    return "ENTER DATA"
                if head == "EXIT":
                    return "EXIT DATA"
                if head == "PARALLEL":
                    return "PARALLEL LOOP"
                return head
        return None

    def _find_end_block(self, lines, search_from, stop_line, omp_constructs):
        """The first OMP END construct after the site, before the next ACC
        region.  A missing END (the recorded amdflang imbalance) yields
        None; a foreign construct between site and END is an error."""
        first_end = None
        for con in omp_constructs:
            lineno = con.directive.spans[0][0]
            if lineno <= search_from:
                continue
            if stop_line and lineno >= stop_line:
                break
            if con.head == END_HEAD:
                first_end = con
                break
            raise ValueError(
                "unexpected OMP construct %r at line %d between the site "
                "ending at line %d and its END block"
                % (con.head, lineno, search_from))
        if first_end is None:
            return None
        inner = [span[0] - 1 for span in first_end.directive.spans]
        lo, hi = expand_block(lines, min(inner), max(inner))
        return (lo, hi)

    def omp_source_lines(self, lines):
        """Indices of the site's OpenMP-side lines in the source."""
        out = []
        if self.elif_idx is not None:
            out.extend(range(self.elif_idx, self.region[1] + 1))
        for span in (self.appendage, self.ends):
            if span:
                out.extend(range(span[0], span[1] + 1))
        return out

    def omp_config_lines(self):
        """The site's OpenMP side as recorded in the config."""
        entry = self.entry or {}
        out = []
        if self.elif_idx is not None:
            out.append("ELIF")
        # The branch is the region's OpenMP text: paired against the elif
        # branch before retirement, the sole region content after it.
        out.extend(entry.get("branch", []))
        if self.elif_idx is not None:
            out.append("ENDIF")
        out.extend(entry.get("appendage", []))
        out.extend(entry.get("ends", []))
        return out


def detect_sites(lines, directives):
    """All backend-dispatch sites of the file, in order."""
    acc_constructs = []
    omp_constructs = []
    for d in directives:
        try:
            con = td.parse(d)
        except ValueError:
            continue
        (acc_constructs if d.family == "acc" else omp_constructs).append(con)

    sites = []
    i = 0
    n = len(lines)
    while i < n:
        if CPP_IF_OPENACC.match(lines[i].strip()):
            region_end, elif_idx = match_region(lines, i)
            next_acc_line = None
            j = region_end + 1
            while j < n:
                if CPP_IF_OPENACC.match(lines[j].strip()):
                    next_acc_line = j + 1
                    break
                j += 1
            site = Site(lines, i, region_end, elif_idx,
                        omp_constructs, next_acc_line)
            sites.append(site)
            i = site.site_end + 1
        else:
            i += 1
    _assign_keys(sites, acc_constructs)
    return sites, acc_constructs, omp_constructs


def _assign_keys(sites, acc_constructs):
    """(head, occurrence) keys, counted over site-first constructs only."""
    counts = {}
    for site in sites:
        lo, hi = site.acc_span
        site.site_acc = [c for c in acc_constructs
                         if lo <= c.directive.spans[0][0] - 1 <= hi]
        if not site.site_acc:
            continue
        first = site.site_acc[0]
        counts[first.head] = counts.get(first.head, 0) + 1
        site.key = (first.head, counts[first.head])
        site.acc_canonical = [c.canonical() for c in site.site_acc]


# ---------------------------------------------------------------------------
# Config lookup and per-site validation
# ---------------------------------------------------------------------------

def _config_entries(filename):
    base = os.path.basename(filename)
    if base in cfg.CONFIG:
        return cfg.CONFIG[base]
    raise SystemExit("generate_omp_variant: no config section for %s" % base)


def _has_omp_text(site):
    """True while the site still carries hand-written OpenMP text in the
    source (pre-retirement); False for a retired source, where the
    OpenMP side is reconstructed from the translation and the config."""
    return (site.omp_span is not None or site.appendage is not None
            or site.ends is not None)


def classify_sites(sites, filename):
    """Attach config entries; classify simple vs config vs unmapped."""
    entries = _config_entries(filename)
    used = set()
    for site in sites:
        if site.key is None:
            site.kind = "comment-only"
            continue
        single = (site.omp_span is not None and site.appendage is None
                  and site.omp_span[1] - site.omp_span[0] == 0)
        if single:
            site.kind = "simple"
            continue
        if not _has_omp_text(site):
            # Retired source: the OpenMP side is reconstructed from the
            # recorded config slices when one exists, else derived from
            # the translation (a future plain site needs no entry).
            for idx, cand in enumerate(entries):
                if (cand["head"], cand["occurrence"]) == site.key \
                        and idx not in used:
                    site.entry = cand
                    site.kind = "config"
                    used.add(idx)
                    break
            else:
                site.kind = "simple"
            continue
        for idx, cand in enumerate(entries):
            if (cand["head"], cand["occurrence"]) == site.key \
                    and idx not in used:
                site.entry = cand
                site.kind = "config"
                used.add(idx)
                break
        else:
            site.kind = "unmapped"
    unused = [e for i, e in enumerate(entries) if i not in used]
    return unused


def omp_constructs_of(omp_lines):
    """Parse OMP constructs out of raw directive-bearing lines (cpp allowed
    between continuation pieces, as in the source)."""
    scanner = td.Scanner()
    for lineno, raw in omp_lines:
        scanner.feed(lineno, raw)
    result = []
    for d in scanner.finish():
        if d.family != "omp":
            continue
        try:
            result.append(td.parse(d))
        except ValueError:
            result.append(None)
    return result


def pair_constructs(acc, omp_raw):
    """Pair one site's ACC constructs against its OMP constructs.

    Mirrors the walk of translate_directives.validate for one site:
    compiler-conditional OMP duplicates collapse; structural ENDs and
    dropped WAITs are consumed; anything else must pair and classify.
    """
    verdicts = []
    failures = 0
    omp = []
    i = 0
    while i < len(omp_raw):
        j = i
        while j + 1 < len(omp_raw) and omp_raw[j] is not None \
                and omp_raw[j + 1] is not None \
                and td._duplicate_variant(omp_raw[j], omp_raw[j + 1]):
            j += 1
        omp.append(omp_raw[i])
        i = j + 1
    ai = oi = 0
    while ai < len(acc) or oi < len(omp):
        a = acc[ai] if ai < len(acc) else None
        o = omp[oi] if oi < len(omp) else None
        if a is not None and o is None:
            verdicts.append("unpaired-acc")
            failures += 1
            ai += 1
            continue
        if a is not None and a.head == "WAIT":
            verdicts.append("WAIT-dropped")
            ai += 1
            continue
        if a is None or (o is not None and not td._expected_pair(a, o)):
            if o is None:
                if a is None:
                    # Unparseable OMP construct with no ACC construct
                    # left: consume the OMP side.  (Advancing ai here --
                    # the previous behaviour -- spins forever.)
                    verdicts.append("unparseable-omp")
                    failures += 1
                    oi += 1
                    continue
                verdicts.append("unpaired-acc")
                failures += 1
                ai += 1
                continue
            verdicts.append("structural-end" if o.head.startswith("END")
                            else "hand-only %s" % o.head)
            oi += 1
            continue
        gen = td.translate(a)
        if gen is None:
            verdicts.append("untranslatable")
            failures += 1
            ai += 1
            continue
        verdict = td.classify(gen, o)
        verdicts.append(verdict)
        if verdict == "MISMATCH":
            failures += 1
        ai += 1
        oi += 1
    return verdicts, failures


def site_omp_lines(site, lines):
    """The site's OMP side as (lineno, raw) pairs -- from the source spans
    when the site still carries hand text, else from the config slices."""
    if site.omp_span is not None or site.appendage is not None \
            or site.ends is not None:
        return [(k + 1, lines[k]) for k in site.omp_source_lines(lines)]
    if site.entry is not None:
        enumerated = []
        lineno = 0
        for raw in site.omp_config_lines():
            if raw in ("ELIF", "ENDIF"):
                continue
            lineno += 1
            enumerated.append((lineno, raw))
        return enumerated
    return []


def _simple_site_end_ok(site, lines):
    """A simple parallel-loop site's END block must be exactly the derived
    structural END (so the resolver can regenerate it after retirement)."""
    if site.ends is None:
        return "simple parallel-loop site has no END block"
    end_lines = [lines[k] for k in range(site.ends[0], site.ends[1] + 1)]
    content = [l.strip() for l in end_lines if l.strip()
               and not l.strip().startswith("#")]
    expected = "!$omp " + END_HEAD.lower()
    if len(content) != 1 or content[0].lower() != expected:
        return "simple site END block is not the bare structural END: %r" \
            % (content,)
    return None


def _fail_on_problems(sites, unused, path, lines):
    problems = []
    for site in sites:
        where = "line %d" % (site.region[0] + 1)
        if site.kind == "unmapped":
            problems.append(
                "%s: non-simple site %s#%s has no config entry"
                % (where, site.key[0], site.key[1]))
            continue
        if site.entry is not None:
            if site.entry.get("acc") != site.acc_canonical:
                problems.append(
                    "%s: config entry %s#%s ACC signature drifted:\n"
                    "      config: %s\n      source: %s"
                    % (where, site.key[0], site.key[1],
                       site.entry.get("acc"), site.acc_canonical))
            if _has_omp_text(site):
                # While the hand text exists, the recorded slices must
                # still match it byte for byte (drift guard).  After
                # retirement there is nothing to compare against: the
                # config is the record, and the pairing below still
                # pins its OpenMP constructs to the ACC constructs.
                source_side = []
                config_side = []
                if site.elif_idx is not None:
                    source_side.extend(
                        lines[k] for k in range(site.elif_idx,
                                                site.region[1] + 1))
                    config_side.append(lines[site.elif_idx])
                    config_side.extend(site.entry.get("branch", []))
                    config_side.append(lines[site.region[1]])
                for span in (site.appendage, site.ends):
                    if span:
                        source_side.extend(lines[span[0]:span[1] + 1])
                config_side.extend(site.entry.get("appendage", []))
                config_side.extend(site.entry.get("ends", []))
                if source_side != config_side:
                    problems.append(
                        "%s: config slices for %s#%s do not match the source"
                        % (where, site.key[0], site.key[1]))
        if site.kind == "simple":
            head = site.key[0] if site.key else ""
            if head == "PARALLEL LOOP" and _has_omp_text(site):
                problem = _simple_site_end_ok(site, lines)
                if problem:
                    problems.append("%s: %s" % (where, problem))
        if site.kind == "simple" and not _has_omp_text(site):
            # Retired simple site: the OpenMP side is derived, so the
            # check is that the derivation exists at all (the resolve
            # mode refuses to emit a product without it).
            gen = td.translate(site.site_acc[0]) if site.site_acc else None
            if gen is None:
                site.verdicts = ["untranslatable"]
                problems.append(
                    "%s: simple site %s ACC construct is not translatable"
                    % (where, site.key))
            else:
                site.verdicts = ["derived"]
        else:
            raw = site_omp_lines(site, lines)
            verdicts, failures = pair_constructs(site.site_acc,
                                                 omp_constructs_of(raw))
            site.verdicts = verdicts
            if failures:
                problems.append(
                    "%s: site %s pairing reports %s"
                    % (where, site.key, verdicts))
    if unused:
        for entry in unused:
            problems.append("unused config entry %s#%s"
                            % (entry["head"], entry["occurrence"]))
    if problems:
        for p in problems:
            print("   CONFIG PROBLEM: %s" % p)
        raise SystemExit("generate_omp_variant: %d problem(s) in %s"
                         % (len(problems), path))


# ---------------------------------------------------------------------------
# Modes
# ---------------------------------------------------------------------------

def _analyze(in_path, config_key=None):
    with open(in_path) as handle:
        lines = handle.read().splitlines()
    directives = td.scan_file(in_path)
    sites, acc_constructs, omp_constructs = detect_sites(lines, directives)
    unused = classify_sites(sites, config_key or in_path)
    _fail_on_problems(sites, unused, in_path, lines)
    return lines, sites, acc_constructs


def _covered_spans(sites):
    covered = set()
    for site in sites:
        covered.update(range(site.region[0], site.region[1] + 1))
        for span in (site.appendage, site.ends):
            if span:
                covered.update(range(span[0], span[1] + 1))
    return covered


def _stray_directives(lines, sites):
    covered = _covered_spans(sites)
    return [k for k, line in enumerate(lines)
            if (is_omp_directive(line) or is_acc_directive(line))
            and k not in covered]


def generate(in_path, out_path, config_key=None):
    """In-place variant: simple sites from the translation, config sites
    from the recorded slices.  Byte fixed point on the committed sources."""
    if _model_of(in_path) == "derived":
        raise SystemExit(
            "generate: %s is a derived-model source (no hand OpenMP text "
            "to replace); use --resolve/--inventory"
            % os.path.basename(in_path))
    lines, sites, acc_constructs = _analyze(in_path, config_key)

    replacements = []
    for site in sites:
        if site.kind == "simple":
            if site.omp_span is None:
                # Retired source: the OpenMP side no longer lives in the
                # file; it is derived at resolve time.
                continue
            lo, hi = site.acc_span
            construct = next(
                (c for c in acc_constructs
                 if lo <= c.directive.spans[0][0] - 1 <= hi), None)
            gen = td.translate(construct)
            if gen is None:
                continue
            start, stop = site.omp_span
            indent = re.match(r"\s*", lines[start]).group(0)
            new_lines = [indent + l for l in wrap_directive(gen.canonical())]
            replacements.append((start, stop, new_lines))
        elif site.kind == "config":
            entry = site.entry
            if site.elif_idx is not None:
                replacements.append((
                    site.elif_idx, site.region[1],
                    [lines[site.elif_idx]] + entry.get("branch", [])
                    + [lines[site.region[1]]]))
            for key_name in ("appendage", "ends"):
                span = getattr(site, key_name)
                if span is not None:
                    replacements.append((
                        span[0], span[1], entry.get(key_name, [])))
    changed = 0
    for start, stop, new_lines in replacements:
        if lines[start:stop + 1] != new_lines:
            changed += 1
            print("   NOTE line %d: replaced hand text" % (start + 1))
            print("     was: %s" % lines[start].strip()[:100])
            print("     now: %s" % new_lines[0].strip()[:100] if new_lines
                  else "     now: <removed>")
    replacements.reverse()
    for start, stop, new_lines in replacements:
        lines[start:stop + 1] = new_lines

    with open(out_path, "w") as handle:
        handle.write("\n".join(lines) + "\n")
    print("generated %s: %d site spans, %d changed (%d ACC constructs)"
          % (out_path, len(replacements), changed, len(acc_constructs)))
    return out_path


def _code_head(line):
    """Lowercased Fortran code part of a line (comment part removed)."""
    stripped = line.strip()
    if stripped.startswith("!"):
        return ""
    return stripped.split("!", 1)[0].strip().lower()


DO_START = re.compile(r"do\b", re.I)
DO_END = re.compile(r"end\s*do\b|enddo\b", re.I)


def _loop_body_end(lines, after_idx):
    """Index of the line closing the do-nest that follows a site.

    The retired source keeps the (backend-neutral) loop body between the
    guard region and where the guarded OMP END block used to sit; the
    resolver re-inserts the END directly after the body's closing end-do,
    which is where that block stood (verified line-adjacent for every
    site of these solvers)."""
    i = after_idx + 1
    n = len(lines)
    while i < n and (is_blank(lines[i]) or not _code_head(lines[i])):
        i += 1
    if i >= n or not DO_START.match(_code_head(lines[i])):
        raise ValueError("no do-loop follows the site ending at line %d"
                         % (after_idx + 1))
    depth = 0
    while i < n:
        code = _code_head(lines[i])
        if DO_START.match(code):
            depth += 1
        elif DO_END.match(code):
            depth -= 1
            if depth == 0:
                return i
        i += 1
    raise ValueError("unbalanced do-nest after line %d" % (after_idx + 1))


def _appendage_anchor(lines, region_end, lead_blanks):
    """Insertion index for a retired site's appendage.

    The recorded slice sat `lead_blanks` blank lines below the region's
    closing #endif; the remaining blank(s) separated it from what follows
    and stay after the re-inserted content."""
    i = region_end + 1
    n = len(lines)
    while i < n and is_blank(lines[i]):
        i += 1
    if lead_blanks > i - (region_end + 1):
        raise ValueError("appendage lead_blanks %d exceeds the %d blank "
                         "lines after the region ending at line %d"
                         % (lead_blanks, i - (region_end + 1),
                            region_end + 1))
    return i - lead_blanks


def resolve(in_path, out_path):
    """Backend-resolved OpenMP product: OpenMP text unconditional at every
    site, ACC branch and backend scaffolding dropped.  On a retired source
    the OpenMP text comes from the translation (simple sites) and the
    recorded config slices (config sites)."""
    if _model_of(in_path) == "derived":
        return resolve_derived(in_path, out_path)
    lines, sites, acc_constructs = _analyze(in_path)
    stray = _stray_directives(lines, sites)
    if stray:
        raise SystemExit(
            "resolve: directives outside any site, first at line %d"
            % (stray[0] + 1))

    replacements = []
    for site in sites:
        retired = not _has_omp_text(site)
        if site.kind == "simple":
            lo, hi = site.acc_span
            construct = next(
                (c for c in acc_constructs
                 if lo <= c.directive.spans[0][0] - 1 <= hi), None)
            gen = td.translate(construct) if construct is not None else None
            if gen is None:
                raise SystemExit(
                    "resolve: simple site %s at line %d has no "
                    "translation" % (site.key, site.region[0] + 1))
            indent_src = lines[site.omp_span[0]] if site.omp_span \
                is not None else lines[site.region[0] + 1]
            indent = re.match(r"\s*", indent_src).group(0)
            new_lines = [indent + l
                         for l in wrap_directive(gen.canonical())]
            replacements.append((site.region[0], site.region[1],
                                 new_lines))
            if construct.head == "PARALLEL LOOP":
                if retired:
                    body_end = _loop_body_end(lines, site.region[1])
                    replacements.append(
                        (body_end + 1, body_end,
                         [indent + "!$OMP " + END_HEAD]))
                elif site.ends:
                    end_indent = re.match(
                        r"\s*", lines[site.ends[0] + 1]).group(0)
                    replacements.append((site.ends[0], site.ends[1],
                                         [end_indent + "!$OMP " + END_HEAD]))
        elif site.kind == "config":
            entry = site.entry
            replacements.append((site.region[0], site.region[1],
                                 entry.get("branch", [])))
            if retired:
                if entry.get("appendage"):
                    start = _appendage_anchor(
                        lines, site.region[1],
                        entry.get("appendage_lead_blanks", 0))
                    replacements.append((start, start - 1,
                                         list(entry["appendage"])))
                if entry.get("ends"):
                    body_end = _loop_body_end(lines, site.region[1])
                    replacements.append((body_end + 1, body_end,
                                         list(entry["ends"])))
            else:
                for key_name in ("appendage", "ends"):
                    span = getattr(site, key_name)
                    if span is not None:
                        replacements.append((span[0], span[1],
                                             entry.get(key_name, [])))
        # comment-only regions are left verbatim
    replacements.reverse()
    previous_start = None
    for start, stop, new_lines in replacements:
        if previous_start is not None and start >= previous_start:
            raise SystemExit("resolve: overlapping replacements at line %d"
                             % (start + 1))
        previous_start = start
        lines[start:stop + 1] = new_lines

    with open(out_path, "w") as handle:
        handle.write("\n".join(lines) + "\n")
    print("resolved %s: %d sites (%d config, %d simple)"
          % (out_path, len(sites),
             sum(1 for s in sites if s.kind == "config"),
             sum(1 for s in sites if s.kind == "simple")))
    return out_path


def strip(in_path, out_path):
    """Remove the entire OpenMP side (retirement transformation)."""
    if _model_of(in_path) == "derived":
        raise SystemExit(
            "strip: %s is a derived-model source (nothing to retire); "
            "use --resolve/--inventory" % os.path.basename(in_path))
    lines, sites, acc_constructs = _analyze(in_path)
    doomed = set()
    for site in sites:
        if site.kind == "comment-only":
            continue
        if site.elif_idx is not None:
            doomed.update(range(site.elif_idx, site.region[1]))
        for span in (site.appendage, site.ends):
            if span:
                doomed.update(range(span[0], span[1] + 1))
    out = [line for k, line in enumerate(lines) if k not in doomed]
    leftovers = [k for k, line in enumerate(out) if is_omp_directive(line)]
    if leftovers:
        raise SystemExit("strip: OMP directives remain, first at line %d"
                         % (leftovers[0] + 1))
    with open(out_path, "w") as handle:
        handle.write("\n".join(out) + "\n")
    print("stripped %s: removed %d of %d lines"
          % (out_path, len(lines) - len(out), len(lines)))
    return out_path


def scaffold_config(in_path):
    """Print ready-to-paste config entries extracted from the source."""
    if _model_of(in_path) == "derived":
        raise SystemExit(
            "scaffold-config: %s is a derived-model source; overrides are "
            "recorded in cfg.DERIVED_CONFIG with \"omp\" line slices"
            % os.path.basename(in_path))
    with open(in_path) as handle:
        lines = handle.read().splitlines()
    directives = td.scan_file(in_path)
    sites, acc_constructs, omp_constructs = detect_sites(lines, directives)
    classify_sites(sites, in_path)
    print("    # %s" % os.path.basename(in_path))
    for site in sites:
        if site.kind != "unmapped" or site.key is None:
            continue
        branch = []
        if site.elif_idx is not None:
            branch = [lines[k] for k in range(site.elif_idx + 1,
                                              site.region[1])]
        appendage = [lines[k] for k in range(site.appendage[0],
                                             site.appendage[1] + 1)] \
            if site.appendage else []
        ends = [lines[k] for k in range(site.ends[0], site.ends[1] + 1)] \
            if site.ends else []
        print("        {")
        print('         "head": %r, "occurrence": %d,' % site.key)
        print('         "acc": %r,' % (site.acc_canonical,))
        print('         "branch": %r,' % (branch,))
        print('         "appendage": %r,' % (appendage,))
        print('         "ends": %r,' % (ends,))
        print('         "note": "TODO",')
        print("        },")
    return 0


def inventory(in_path):
    if _model_of(in_path) == "derived":
        return inventory_derived(in_path)
    with open(in_path) as handle:
        lines = handle.read().splitlines()
    directives = td.scan_file(in_path)
    sites, acc_constructs, omp_constructs = detect_sites(lines, directives)
    unused = classify_sites(sites, in_path)
    failures = 0
    print("== %s: %d ACC constructs, %d OMP constructs, %d sites"
          % (in_path, len(acc_constructs), len(omp_constructs), len(sites)))
    for site in sites:
        span = site.region[0] + 1, site.site_end + 1
        key = ("%s#%s" % site.key) if site.key else "-"
        verdicts = ",".join(site.verdicts or []) or "-"
        print("   lines %5d-%-5d %-12s %-16s %s"
              % (span[0], span[1], site.kind, key, verdicts))
        if site.kind == "unmapped":
            failures += 1
    if unused:
        failures += 1
        for entry in unused:
            print("   UNUSED config entry %s#%s"
                  % (entry["head"], entry["occurrence"]))
    stray = _stray_directives(lines, sites)
    if stray:
        failures += 1
        print("   STRAY directives outside sites, first at line %d"
              % (stray[0] + 1))
    print("INVENTORY %s" % ("FAILED" if failures else "PASSED"))
    return 1 if failures else 0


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


def check(in_path, out_path):
    """Fixed point against the input; pairing intact; idempotent."""
    if _model_of(in_path) == "derived":
        raise SystemExit(
            "check: %s is a derived-model source; validation is the "
            "inventory plus a byte-pinned resolve product"
            % os.path.basename(in_path))
    failures = 0
    with open(in_path) as a, open(out_path) as b:
        a_lines, b_lines = a.read().splitlines(), b.read().splitlines()

    directives = td.scan_file(in_path)
    sites, acc_constructs, omp_constructs = detect_sites(a_lines, directives)
    allowed = set()
    for site in sites:
        if site.kind == "comment-only":
            continue
        if site.elif_idx is not None:
            allowed.update(range(site.elif_idx, site.region[1] + 1))
        for span in (site.appendage, site.ends):
            if span:
                allowed.update(range(span[0], span[1] + 1))

    changed = 0
    for tag, i1, i2, _, _ in difflib.SequenceMatcher(
            None, a_lines, b_lines, autojunk=False).get_opcodes():
        if tag == "equal" or i1 == i2:
            continue
        outside = [k for k in range(i1, i2) if k not in allowed]
        changed += i2 - i1
        if outside:
            failures += 1
            print("   CHECK FAILED: changed lines outside site spans "
                  "(first at input line %d)" % (outside[0] + 1))
            break
    print("   diff: %d changed lines, all inside the %d sites"
          % (changed, len(sites)))

    if a_lines != b_lines:
        failures += 1
        print("   CHECK FAILED: output is not byte-identical to the input "
              "(the config must fully regenerate the hand OpenMP text)")
    else:
        print("   fixed point: output equals the committed source")

    buf = io.StringIO()
    if any(is_omp_directive(l) for l in a_lines):
        with contextlib.redirect_stdout(buf):
            pair_failures = td.validate([out_path])
        if pair_failures:
            failures += 1
            print("   CHECK FAILED: pairing validator reports failures on output")
            print(buf.getvalue()[-800:])
        else:
            print("   pairing validator clean on the generated file")
    else:
        # Retired source: no hand OpenMP text to validate against; the
        # per-site pairing (config slices vs ACC constructs, zero
        # MISMATCH) is enforced by the analysis above.
        print("   pairing validator: retired source, per-site config "
              "pairing enforced by the analysis")

    fd, tmp = tempfile.mkstemp(suffix=".F90")
    os.close(fd)
    try:
        quiet = io.StringIO()
        with contextlib.redirect_stdout(quiet):
            generate(out_path, tmp,
                     config_key=os.path.basename(in_path))
        with open(out_path) as b, open(tmp) as t:
            if b.read() != t.read():
                failures += 1
                print("   CHECK FAILED: regeneration is not idempotent")
            else:
                print("   idempotence: regeneration is a fixed point")
    finally:
        os.unlink(tmp)

    if failures:
        print("CHECK FAILED (%d)" % failures)
        return 1
    print("CHECK PASSED")
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--resolve", action="store_true")
    parser.add_argument("--strip", action="store_true")
    parser.add_argument("--inventory", action="store_true")
    parser.add_argument("--scaffold-config", action="store_true")
    parser.add_argument("source")
    parser.add_argument("output", nargs="?")
    args = parser.parse_args()
    if args.inventory:
        return inventory(args.source)
    if args.scaffold_config:
        return scaffold_config(args.source)
    if not args.output:
        parser.error("an output path is required unless --inventory is given")
    if args.resolve:
        resolve(args.source, args.output)
        return 0
    if args.strip:
        strip(args.source, args.output)
        return 0
    generate(args.source, args.output)
    if args.check:
        return check(args.source, args.output)
    return 0


# ---------------------------------------------------------------------------
# Derived model (M-B): ACC-only sources that never carried hand OpenMP
# text.  Resolve translates every ACC construct in place (table-driven,
# hard error outside the recorded vocabulary), keeps pure _OPENACC guard
# regions unconditionally as the device path, and drops their host
# #else branches.  Per-construct recorded overrides come from
# cfg.DERIVED_CONFIG when the mechanical translation is not sufficient.
# ---------------------------------------------------------------------------

CPP_OPENACC_IF = re.compile(
    r"^#\s*(?:if\s+defined\s*\(\s*_OPENACC\s*\)|ifdef\s+_OPENACC)\s*$", re.I)
CPP_NEGATED_OPENACC = re.compile(
    r"^#\s*(?:ifndef\s+_OPENACC|if\s+!defined\s*\(\s*_OPENACC\s*\))\s*$",
    re.I)


class AccRegion(object):
    """One pure `#if(/ifdef) _OPENACC` guard region (0-based indices)."""

    __slots__ = ("open", "else_idx", "close", "children")

    def __init__(self, open_idx):
        self.open = open_idx
        self.else_idx = None
        self.close = None
        self.children = []


def _iter_regions(regions):
    for region in regions:
        yield region
        for child in _iter_regions(region.children):
            yield child


def _find_acc_regions(lines):
    """All _OPENACC guard regions of the file, nested.

    An #elif directly inside such a region is a hard error: derived
    sources never had an OpenMP branch."""
    top = []
    stack = []  # [region_or_None, else_seen]
    for idx, raw in enumerate(lines):
        stripped = raw.strip()
        if not stripped.startswith("#"):
            continue
        if td.CPP_IF.match(stripped):
            region = AccRegion(idx) if CPP_OPENACC_IF.match(stripped) else None
            stack.append([region, False])
        elif td.CPP_ELIF.match(stripped):
            if stack and stack[-1][0] is not None:
                raise SystemExit(
                    "derived model: #elif at line %d inside an _OPENACC "
                    "guard region -- no OpenMP branch is expected in a "
                    "derived source" % (idx + 1))
        elif td.CPP_ELSE.match(stripped):
            if stack:
                if stack[-1][0] is not None:
                    stack[-1][0].else_idx = idx
                stack[-1][1] = True
        elif td.CPP_ENDIF.match(stripped):
            if stack:
                region = stack.pop()[0]
                if region is not None:
                    region.close = idx
                    parent = None
                    for entry in reversed(stack):
                        if entry[0] is not None:
                            parent = entry[0]
                            break
                    if parent is not None:
                        parent.children.append(region)
                    else:
                        top.append(region)
    if stack:
        raise SystemExit("derived model: unbalanced cpp conditionals")
    for region in _iter_regions(top):
        if region.close is None:
            raise SystemExit("derived model: unclosed _OPENACC region "
                             "opened at line %d" % (region.open + 1))
    return top


class _DerivedContext(object):
    """Per-file resolve state: construct lookup, occurrence keys, config
    overrides, rendered bookkeeping."""

    def __init__(self, lines, acc_constructs, entries):
        self.lines = lines
        self.start_at = {}
        for con in acc_constructs:
            self.start_at[con.directive.spans[0][0] - 1] = con
        self.entries = entries
        self.used = set()
        self.counts = {}
        self.report = []
        self.rendered_starts = set()

    def render(self, con):
        """Resolved lines for one ACC construct (may be empty for the
        recorded safe drops)."""
        head = con.head
        occurrence = self.counts.get(head, 0) + 1
        self.counts[head] = occurrence
        key = (head, occurrence)
        start_idx = con.directive.spans[0][0] - 1
        self.rendered_starts.add(start_idx)
        indent = re.match(r"\s*", self.lines[start_idx]).group(0)
        entry = None
        for idx, cand in enumerate(self.entries):
            if (cand.get("head"), cand.get("occurrence")) == key \
                    and idx not in self.used:
                entry = cand
                self.used.add(idx)
                break
        if entry is not None:
            if entry.get("acc") != [con.canonical()]:
                raise SystemExit(
                    "derived config entry %s#%d ACC signature drifted:\n"
                    "      config: %s\n      source: %s"
                    % (head, occurrence, entry.get("acc"),
                       [con.canonical()]))
            lines = list(entry.get("omp", []))
            verdict = "config"
        else:
            gen = td.translate(con)
            if gen is None:
                # Recorded safe drop (WAIT, nested LOOP SEQ).
                self.report.append((key, "dropped", 0, start_idx + 1))
                return []
            lines = [indent + l for l in wrap_directive(gen.canonical())]
            verdict = "translated"
        self.report.append((key, verdict, len(lines), start_idx + 1))
        return lines


def _resolve_block(lines, lo, hi, children, ctx):
    """Resolved text of lines[lo:hi).

    Guard regions among `children` contribute their kept block resolved
    recursively (their #else branch, host fallback, is dropped); this
    level's own ACC constructs translate in place."""
    child_at = dict((region.open, region) for region in children)
    out = []
    i = lo
    while i < hi:
        region = child_at.get(i)
        if region is not None:
            kept_hi = region.else_idx if region.else_idx is not None \
                else region.close
            out.extend(_resolve_block(lines, region.open + 1, kept_hi,
                                      region.children, ctx))
            i = region.close + 1
            continue
        raw = lines[i]
        if CPP_NEGATED_OPENACC.match(raw.strip()):
            raise SystemExit(
                "derived resolve: negated _OPENACC conditional at line %d "
                "would compile host text into the device product"
                % (i + 1))
        con = ctx.start_at.get(i)
        if con is None:
            out.append(raw)
            i += 1
            continue
        out.extend(ctx.render(con))
        # 1-based last-span line number == next 0-based index.
        i = con.directive.spans[-1][0]
    return out


def resolve_derived(in_path, out_path):
    """Backend-resolved OpenMP product of a derived-model source."""
    with open(in_path) as handle:
        lines = handle.read().splitlines()
    directives = td.scan_file(in_path)
    acc_constructs = []
    omp_passthrough = 0
    for d in directives:
        if d.family != "acc":
            # Unconditional OpenMP hints in the committed source (e.g.
            # !$omp simd reduction on host summation loops) pass through
            # verbatim; they are not site-managed.
            omp_passthrough += 1
            continue
        try:
            acc_constructs.append(td.parse(d))
        except ValueError as exc:
            raise SystemExit("derived resolve: %s" % exc)
    top_regions = _find_acc_regions(lines)
    entries = cfg.DERIVED_CONFIG.get(os.path.basename(in_path), [])
    ctx = _DerivedContext(lines, acc_constructs, entries)
    try:
        out = _resolve_block(lines, 0, len(lines), top_regions, ctx)
    except ValueError as exc:
        raise SystemExit("derived resolve: %s" % exc)

    # Coverage: every ACC construct is either rendered or sat inside a
    # dropped #else branch (removed with the host fallback).
    dropped_spans = [(region.else_idx, region.close)
                     for region in _iter_regions(top_regions)
                     if region.else_idx is not None]
    uncovered = []
    for start_idx, con in sorted(ctx.start_at.items()):
        if start_idx in ctx.rendered_starts:
            continue
        if not any(else_idx < start_idx < close
                   for else_idx, close in dropped_spans):
            uncovered.append(start_idx + 1)
    if uncovered:
        raise SystemExit(
            "derived resolve: ACC construct(s) outside every region and "
            "every dropped branch, first at line %d" % uncovered[0])
    unused = [entry for idx, entry in enumerate(entries)
              if idx not in ctx.used]
    if unused:
        for entry in unused:
            print("   UNUSED derived config entry %s#%s"
                  % (entry.get("head"), entry.get("occurrence")))
        raise SystemExit("derived resolve: unused config entries")

    with open(out_path, "w") as handle:
        handle.write("\n".join(out) + "\n")
    n_regions = len(list(_iter_regions(top_regions)))
    n_translated = sum(1 for _, verdict, _, _ in ctx.report
                       if verdict == "translated")
    n_dropped = sum(1 for _, verdict, _, _ in ctx.report
                    if verdict == "dropped")
    n_config = sum(1 for _, verdict, _, _ in ctx.report
                   if verdict == "config")
    print("resolved %s: %d guard regions, %d constructs translated, "
          "%d dropped, %d from config, %d omp pass-through (%d ACC "
          "constructs)"
          % (out_path, n_regions, n_translated, n_dropped, n_config,
             omp_passthrough, len(acc_constructs)))
    return out_path


def inventory_derived(in_path):
    """Site inventory for a derived-model source."""
    with open(in_path) as handle:
        lines = handle.read().splitlines()
    directives = td.scan_file(in_path)
    acc_constructs = []
    omp_count = 0
    for d in directives:
        if d.family != "acc":
            omp_count += 1
            continue
        try:
            acc_constructs.append(td.parse(d))
        except ValueError as exc:
            print("   PARSE FAILURE line %d: %s" % (d.spans[0][0], exc))
    top_regions = _find_acc_regions(lines)
    entries = cfg.DERIVED_CONFIG.get(os.path.basename(in_path), [])
    ctx = _DerivedContext(lines, acc_constructs, entries)
    failures = 0
    print("== %s: %d ACC constructs, %d OMP constructs (pass-through), "
          "%d guard regions (derived model)"
          % (in_path, len(acc_constructs), omp_count,
             len(list(_iter_regions(top_regions)))))
    for region in _iter_regions(top_regions):
        span = (region.else_idx or region.close) - region.open - 1
        print("   region lines %5d-%-5d (kept %d lines, %s)"
              % (region.open + 1, region.close + 1,
                 span if region.else_idx is None
                 else region.else_idx - region.open - 1,
                 "with host #else" if region.else_idx is not None
                 else "no #else"))
    for start_idx, con in sorted(ctx.start_at.items()):
        try:
            ctx.render(con)
        except ValueError as exc:
            failures += 1
            print("   TRANSLATE FAILURE line %d: %s" % (start_idx + 1, exc))
        except SystemExit as exc:
            failures += 1
            print("   CONFIG FAILURE line %d: %s" % (start_idx + 1, exc))
    for key, verdict, _, lineno in ctx.report:
        print("   line %5d  %-12s %s#%s"
              % (lineno, verdict, key[0], key[1]))
    dropped_spans = [(region.else_idx, region.close)
                     for region in _iter_regions(top_regions)
                     if region.else_idx is not None]
    for start_idx, con in sorted(ctx.start_at.items()):
        if start_idx in ctx.rendered_starts:
            continue
        if not any(else_idx < start_idx < close
                   for else_idx, close in dropped_spans):
            failures += 1
            print("   UNCOVERED construct at line %d (outside every "
                  "region and dropped branch)" % (start_idx + 1))
    if omp_count:
        print("   %d OMP constructs pass through verbatim (unconditional "
              "committed hints)" % omp_count)
    print("INVENTORY %s" % ("FAILED" if failures else "PASSED"))
    return 1 if failures else 0


def _model_of(path):
    """Backend-variant model of a source (cfg.MODEL, default retired)."""
    return cfg.MODEL.get(os.path.basename(path), "retired")


if __name__ == "__main__":
    sys.exit(main())
