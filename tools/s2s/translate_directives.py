#!/usr/bin/env python3
"""Source-to-source directive translator for ecRad's dual-backend sources.

Translates OpenACC directive constructs to their OpenMP-target equivalents,
table-driven over ecRad's closed directive vocabulary, entirely outside any
compiler IR (ECRAD_GPU_PORTING.md section 3: directives are handled as text
because Loki's fgen requires balanced parentheses per pragma line and our
directives use ACC-style continuations and cpp splits).

Modes:
  validate    Pair every OpenACC construct in a unified dual-backend source
              with its hand-written OpenMP counterpart and classify the
              differences (the M4 "generated == hand" gate).
  emit        Print the generated OpenMP translation of every OpenACC
              construct (what the M5 compile-time stage would splice in).

The CPU build defines neither _OPENACC nor OMPGPU, so directive text never
affects CPU codegen; the tool never rewrites sources in validate mode.
"""

import argparse
import re
import sys

# ---------------------------------------------------------------------------
# Scanning: cpp-guard tracking and continuation-aware directive collection
# ---------------------------------------------------------------------------

CPP_IF = re.compile(r"^#\s*(?:if|ifdef|ifndef)\b(.*)$", re.I)
CPP_ELIF = re.compile(r"^#\s*elif\b(.*)$", re.I)
CPP_ELSE = re.compile(r"^#\s*else\b.*$", re.I)
CPP_ENDIF = re.compile(r"^#\s*endif\b.*$", re.I)
DIRECTIVE_START = re.compile(r"^!\$\s*(acc|omp)\b(.*)$", re.I)
CONTINUE_AMP = re.compile(r"^!\$\s*(acc|omp)&(.*)$", re.I)  # ACC style: !$ACC& ...

# Clauses whose value is compiler tuning rather than semantics.
TUNING_CLAUSES = {"ASYNC", "GANG", "VECTOR", "THREAD_LIMIT", "VECTOR_LENGTH",
                  "NUM_TEAMS", "NUM_WORKERS"}


class Directive:
    """One logical directive: continuation lines merged, cpp guard recorded."""

    def __init__(self, family, text, spans, guard):
        self.family = family        # "acc" or "omp"
        self.text = text            # merged logical text, sentinel stripped
        self.spans = spans          # [(lineno, raw_line), ...], 1-based
        self.guard = guard          # cpp condition labels; "!"-prefixed when negated


def _cond_label(rest):
    m = re.match(r"(?:defined\s*\()?\s*([A-Za-z_][A-Za-z_0-9]*)", rest.strip())
    return m.group(1) if m else (rest.strip() or "?")


class Scanner:
    def __init__(self):
        self.directives = []
        self.stack = []
        self.pending = None  # (family, parts, spans, guard)

    def _flush(self):
        if self.pending is not None:
            family, parts, spans, guard = self.pending
            text = " ".join(p.rstrip("&").strip() for p in parts if p.strip())
            self.directives.append(Directive(family, text, spans, guard))
            self.pending = None

    def feed(self, lineno, raw):
        stripped = raw.strip()
        is_cpp = any(rx.match(stripped)
                     for rx in (CPP_IF, CPP_ELIF, CPP_ELSE, CPP_ENDIF))

        if self.pending is not None and not is_cpp:
            family, parts, spans, guard = self.pending
            cont = CONTINUE_AMP.match(stripped)
            start = DIRECTIVE_START.match(stripped)
            ends_amp = parts[-1].rstrip().endswith("&")
            if (cont and cont.group(1).lower() == family) or \
               (ends_amp and start and start.group(1).lower() == family):
                piece = (cont.group(2) if cont else start.group(2)).strip()
                parts.append(piece)
                spans.append((lineno, raw))
                return
            self._flush()  # unrelated line: directive ended

        if is_cpp:
            m = CPP_IF.match(stripped)
            if m:
                self.stack.append(_cond_label(m.group(1)))
            elif CPP_ELIF.match(stripped) and self.stack:
                self.stack[-1] = _cond_label(CPP_ELIF.match(stripped).group(1))
            elif CPP_ELSE.match(stripped) and self.stack:
                self.stack[-1] = "!" + self.stack[-1].lstrip("!")
            elif CPP_ENDIF.match(stripped) and self.stack:
                self.stack.pop()
            return

        m = DIRECTIVE_START.match(stripped)
        if m:
            self.pending = (m.group(1).lower(), [m.group(2).strip()],
                            [(lineno, raw)], tuple(self.stack))

    def finish(self) -> list:
        self._flush()
        return self.directives


def scan_file(path):
    scanner = Scanner()
    with open(path) as handle:
        for lineno, raw in enumerate(handle, 1):
            scanner.feed(lineno, raw)
    return scanner.finish()


# ---------------------------------------------------------------------------
# Parsing: construct head (longest known match) plus ordered clauses
# ---------------------------------------------------------------------------

ACC_HEADS = [
    "ENTER DATA", "EXIT DATA", "END PARALLEL LOOP", "PARALLEL LOOP",
    "END DATA", "DATA", "END KERNELS", "KERNELS", "END SERIAL", "SERIAL",
    "UPDATE HOST", "UPDATE DEVICE", "UPDATE", "ROUTINE", "WAIT", "LOOP",
]
OMP_HEADS = [
    "END TARGET TEAMS DISTRIBUTE PARALLEL DO", "TARGET TEAMS DISTRIBUTE PARALLEL DO",
    "END TARGET TEAMS DISTRIBUTE", "TARGET TEAMS DISTRIBUTE",
    "END TARGET PARALLEL DO", "TARGET PARALLEL DO",
    "END TARGET PARALLEL", "TARGET PARALLEL",
    "END DISTRIBUTE PARALLEL DO", "DISTRIBUTE PARALLEL DO",
    "END PARALLEL DO", "PARALLEL DO",
    "TARGET ENTER DATA", "TARGET EXIT DATA", "END TARGET DATA", "TARGET DATA",
    "END TARGET", "TARGET UPDATE", "TARGET", "TASKWAIT", "BARRIER", "LOOP",
    "END LOOP",
]

CLAUSE_RE = re.compile(r"([A-Za-z_][A-Za-z_0-9]*)\s*(\([^()]*\))?", re.A)


class Construct:
    """A parsed directive: construct head plus ordered clauses."""

    def __init__(self, directive, head, clauses):
        self.directive = directive  # provenance
        self.head = head
        self.clauses = clauses      # [(NAME, raw_args_or_None), ...] in order

    def clause(self, name):
        for cname, args in self.clauses:
            if cname == name:
                return args
        return None

    def canonical(self):
        return " ".join([self.head] + [n + (a or "") for n, a in self.clauses])

    def clause_set(self):
        return set((n.upper(), a or "") for n, a in self.clauses)


def parse(directive):
    heads = OMP_HEADS if directive.family == "omp" else ACC_HEADS
    upper = directive.text.upper()
    head = None
    for candidate in sorted(heads, key=len, reverse=True):
        if re.match(re.escape(candidate) + r"($|[^A-Za-z0-9_])", upper):
            head = candidate
            break
    if head is None:
        raise ValueError(f"unrecognised {directive.family} directive: "
                         f"{directive.text!r} (line {directive.spans[0][0]})")
    rest = directive.text[len(head):].strip()
    clauses = []
    pos = 0
    while pos < len(rest):
        m = CLAUSE_RE.match(rest[pos:])
        if not m or not m.group(1):
            break
        clauses.append((m.group(1).upper(), m.group(2)))
        pos += m.end()
        while pos < len(rest) and rest[pos] in " \t":
            pos += 1
    return Construct(directive, head, clauses)


# ---------------------------------------------------------------------------
# Translation table: OpenACC construct -> OpenMP-target construct
# ---------------------------------------------------------------------------
# Semantics of the mapping, following the hand translations in
# radiation_mcica_gpoint_{lw,sw}.F90:
#   ENTER DATA CREATE(x)  -> TARGET ENTER DATA MAP(ALLOC: x); ASYNC dropped
#                            (target enter/exit data are synchronous).
#   EXIT DATA DELETE(x)   -> TARGET EXIT DATA MAP(DELETE: x); ASYNC dropped.
#   PARALLEL LOOP         -> TARGET TEAMS DISTRIBUTE PARALLEL DO; GANG/VECTOR
#                            map onto the teams-distribute-parallel-do nesting,
#                            DEFAULT(PRESENT) and PRESENT(...) are implicit for
#                            mapped variables, ASYNC dropped, loop indices and
#                            scalars may need explicit PRIVATE/FIRSTPRIVATE
#                            (deviation class D1).
#   END PARALLEL LOOP     -> END TARGET TEAMS DISTRIBUTE PARALLEL DO.
#   WAIT                  -> dropped: target constructs synchronise implicitly.
#   UPDATE HOST(x)        -> TARGET UPDATE FROM(x) (housekeeping, unused so far).

DROP_IN_LOOP = {"GANG", "VECTOR", "DEFAULT", "ASYNC", "PRESENT",
                "VECTOR_LENGTH", "NUM_WORKERS"}


def translate(con):
    if con.directive.family != "acc":
        raise ValueError("translate() expects an ACC construct")
    if con.head == "ENTER DATA":
        names = con.clause("CREATE")
        if names is None:
            return None
        return Construct(con.directive, "TARGET ENTER DATA",
                         [("MAP", f"(ALLOC:{names[1:-1]})")])
    if con.head == "EXIT DATA":
        names = con.clause("DELETE")
        if names is None:
            return None
        return Construct(con.directive, "TARGET EXIT DATA",
                         [("MAP", f"(DELETE:{names[1:-1]})")])
    if con.head == "PARALLEL LOOP":
        kept = [(n, a) for n, a in con.clauses
                if n in ("COLLAPSE", "PRIVATE")]
        return Construct(con.directive,
                         "TARGET TEAMS DISTRIBUTE PARALLEL DO", kept)
    if con.head == "END PARALLEL LOOP":
        return Construct(con.directive,
                         "END TARGET TEAMS DISTRIBUTE PARALLEL DO", [])
    if con.head == "WAIT":
        return None  # implicit synchronisation in the OMP backend
    return None


# ---------------------------------------------------------------------------
# Validation: pair ACC constructs with hand OMP constructs, classify deltas
# ---------------------------------------------------------------------------

def _duplicate_variant(a, b):
    """Compiler-conditional twins: same head, same non-tuning clauses, and
    twin cpp guards -- identical labels with exactly one negation flipped
    (e.g. (__NVCOMPILER, OMPGPU) vs (!__NVCOMPILER, OMPGPU)).  Constructs
    under differently-shaped guards are distinct loops even when their
    clauses coincide."""
    if a.head != b.head:
        return False
    ga, gb = a.directive.guard, b.directive.guard
    if ga == gb or len(ga) != len(gb):
        return False
    diffs = [i for i in range(len(ga)) if ga[i] != gb[i]]
    if len(diffs) != 1:
        return False
    if ga[diffs[0]].lstrip("!") != gb[diffs[0]].lstrip("!"):
        return False
    sa = {(n, arg) for n, arg in a.clauses if n not in TUNING_CLAUSES}
    sb = {(n, arg) for n, arg in b.clauses if n not in TUNING_CLAUSES}
    return sa == sb


# Clauses whose arguments are comma-separated element lists; compare them at
# element level so that "hand adds loop indices to PRIVATE" is one deviation
# class rather than a text mismatch.
LIST_CLAUSES = {"PRIVATE", "FIRSTPRIVATE", "SHARED", "MAP", "CREATE",
                "DELETE", "COPYIN", "COPYOUT", "PRESENT", "HOST"}

# Clauses that may legitimately appear on the hand side only: launch-shape
# and compiler tuning (including COLLAPSE the hand adds where the ACC form
# leaves the loop nest flat, and the compiler-conditional THREAD_LIMIT
# variants merged from #ifdef __NVCOMPILER splits).
HAND_ONLY_TUNING = TUNING_CLAUSES | {"COLLAPSE"}


def _norm_args(args):
    """Normalize a clause argument string to a tuple of elements."""
    if args is None:
        return None
    inner = args.strip()
    if inner.startswith("(") and inner.endswith(")"):
        inner = inner[1:-1]
    if ":" in inner:  # strip MAP-style qualifiers (ALLOC:, DELETE:, ...)
        _, _, tail = inner.partition(":")
        inner = tail
    inner = "".join(inner.split())
    if not inner:
        return ()
    return tuple(inner.split(","))


def _profile(con):
    """name -> frozenset(elements) for list clauses, else {(value,)}."""
    profile = {}
    for name, args in con.clauses:
        if name in LIST_CLAUSES:
            profile.setdefault(name, set()).update(_norm_args(args) or ())
        else:
            profile.setdefault(name, set()).add(
                "".join((args or "").split()))
    return {n: frozenset(v) for n, v in profile.items()}


def classify(gen, hand):
    """Deviation class for one generated-vs-hand pair."""
    if gen is None:
        return "D3"  # hand construct with no ACC source (e.g. data wrapper)
    gp, hp = _profile(gen), _profile(hand)
    if gen.head != hand.head:
        return "MISMATCH"
    gen_extra = set(gp) - set(hp)
    hand_extra = set(hp) - set(gp)
    if gen_extra or any(gp[n] - hp[n] for n in set(gp) & set(hp)):
        return "MISMATCH"  # generated carries something hand lacks
    if not hand_extra and all(not hp[n] - gp[n] for n in set(gp) & set(hp)):
        return "exact"
    classes = set()
    for name in hand_extra:
        classes.add("D1" if name in ("PRIVATE", "FIRSTPRIVATE") else "D2")
    for name in set(gp) & set(hp):
        if hp[name] - gp[name]:
            classes.add("D1" if name in ("PRIVATE", "FIRSTPRIVATE") else
                        "D2" if name in HAND_ONLY_TUNING else "MISMATCH")
    if "MISMATCH" in classes:
        return "MISMATCH"
    if classes == {"D1"}:
        return "D1"
    if classes == {"D2"}:
        return "D2"
    return "D1+D2"


def validate(paths):
    failures = 0
    for path in paths:
        directives = scan_file(path)
        acc = [parse(d) for d in directives if d.family == "acc"]
        omp_raw = [parse(d) for d in directives if d.family == "omp"]
        # Collapse compiler-conditional OMP duplicates.
        omp = []
        i = 0
        while i < len(omp_raw):
            j = i
            while j + 1 < len(omp_raw) and _duplicate_variant(omp_raw[j], omp_raw[j + 1]):
                j += 1
            omp.append(omp_raw[i])
            i = j + 1
        dup = len(omp_raw) - len(omp)
        print(f"== {path}: {len(acc)} ACC constructs, {len(omp)} hand OMP "
              f"constructs ({dup} compiler-conditional duplicates)")
        counts: dict = {}
        ai = oi = 0
        while ai < len(acc) or oi < len(omp):
            a = acc[ai] if ai < len(acc) else None
            o = omp[oi] if oi < len(omp) else None
            if a is not None and o is None:
                failures += 1
                counts["unpaired-acc"] = counts.get("unpaired-acc", 0) + 1
                print(f"   MISMATCH: ACC {a.head} at line "
                      f"{a.directive.spans[0][0]} has no OMP counterpart")
                ai += 1
                continue
            if a is not None and a.head == "WAIT":
                counts["WAIT-dropped"] = counts.get("WAIT-dropped", 0) + 1
                ai += 1
                continue
            if a is None or (o is not None and
                             not _expected_pair(a, o)):
                if o is None:
                    failures += 1
                    counts["unpaired-acc"] = counts.get("unpaired-acc", 0) + 1
                    print(f"   MISMATCH: ACC {a.head} at line "
                          f"{a.directive.spans[0][0]} has no OMP counterpart")
                    ai += 1
                    continue
                if o.head.startswith("END TARGET TEAMS"):
                    # The ACC combined parallel-loop form needs no END; the
                    # OMP form does.  Structural, not a deviation of content.
                    counts["structural-end"] = counts.get("structural-end", 0) + 1
                elif o.head in ("TARGET DATA", "END TARGET DATA"):
                    counts["D3 data-wrapper"] = counts.get("D3 data-wrapper", 0) + 1
                else:
                    counts[f"D3 hand-only {o.head}"] = \
                        counts.get(f"D3 hand-only {o.head}", 0) + 1
                oi += 1
                continue
            gen = translate(a)
            if gen is None:
                counts["untranslatable"] = counts.get("untranslatable", 0) + 1
                failures += 1
                print(f"   MISMATCH: ACC {a.head} at line "
                      f"{a.directive.spans[0][0]} has no translation")
                ai += 1
                continue
            verdict = classify(gen, o)
            counts[verdict] = counts.get(verdict, 0) + 1
            if verdict == "MISMATCH":
                failures += 1
                print(f"   MISMATCH at line {a.directive.spans[0][0]}:")
                print(f"     ACC:       {a.canonical()}")
                print(f"     generated: {gen.canonical()}")
                print(f"     hand:      {o.canonical()}")
            ai += 1
            oi += 1
        for key in sorted(counts):
            print(f"   {key}: {counts[key]}")
    return failures


def _expected_pair(acc, omp):
    mapping = {
        "ENTER DATA": "TARGET ENTER DATA",
        "EXIT DATA": "TARGET EXIT DATA",
        "PARALLEL LOOP": "TARGET TEAMS DISTRIBUTE PARALLEL DO",
        "END PARALLEL LOOP": "END TARGET TEAMS DISTRIBUTE PARALLEL DO",
    }
    return mapping.get(acc.head) == omp.head


def emit(paths):
    for path in paths:
        print(f"== {path}")
        for d in scan_file(path):
            if d.family != "acc":
                continue
            con = parse(d)
            gen = translate(con)
            gen_text = ("(dropped: implicit in OMP)" if gen is None
                        else gen.canonical())
            print(f"  line {d.spans[0][0]:5d}: {con.canonical()}")
            print(f"            -> {gen_text}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["validate", "emit"])
    parser.add_argument("sources", nargs="+")
    args = parser.parse_args()
    if args.mode == "validate":
        failures = validate(args.sources)
        print("VALIDATION PASSED" if failures == 0
              else f"VALIDATION FAILED ({failures} mismatches)")
        return 1 if failures else 0
    emit(args.sources)
    return 0


if __name__ == "__main__":
    sys.exit(main())
