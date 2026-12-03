# S2S tooling (development-time, M4)

Source-to-source helpers for the dual-backend GPU porting effort. See
`ECRAD_GPU_PORTING.md` (section 3, "S2S tooling base") for the boundary:
mechanical artifacts only, directives handled as text outside any compiler
IR, upstream Loki for IR-level work.

## translate_directives.py

Table-driven OpenACC -> OpenMP-target directive translator and validator.
Pure Python 3 stdlib (runs on the 3.6 benchmark venv and the 3.13 module
python alike).

```
python3 tools/s2s/translate_directives.py validate radiation/radiation_mcica_gpoint_lw.F90 \
    radiation/radiation_mcica_gpoint_sw.F90
python3 tools/s2s/translate_directives.py emit radiation/radiation_mcica_gpoint_lw.F90
```

`validate` pairs every OpenACC construct in a unified dual-backend source
with its hand-written OpenMP counterpart (positionally, with cpp-guard-aware
collapsing of compiler-conditional twins) and classifies the difference:

| Verdict | Meaning |
| --- | --- |
| `exact` | generated and hand OpenMP agree clause-for-clause |
| `D1` | hand adds scalar/loop-index privates (`PRIVATE(jcol, jg)`, `FIRSTPRIVATE(scalars)`) |
| `D2` | hand adds launch-shape/compiler tuning (`THREAD_LIMIT`, `NUM_TEAMS`, `VECTOR_LENGTH`, added `COLLAPSE`) |
| `D1+D2` | both of the above |
| `D3 data-wrapper` | hand-only `TARGET DATA` persistence wrapper (AMD flang path) |
| `structural-end` | hand-only `END TARGET TEAMS DISTRIBUTE PARALLEL DO`; the ACC combined `parallel loop` form ends implicitly, the OMP form needs an explicit END |
| `WAIT-dropped` | `!$ACC WAIT` has no OMP counterpart (target constructs synchronise implicitly) |
| `MISMATCH` | anything else -- the gate fails |

The M4 "generated == hand" gate is: zero `MISMATCH` verdicts across the
unified sources.  As of the M4 work this holds for
`radiation_mcica_gpoint_lw.F90` and `radiation_mcica_gpoint_sw.F90`
(21+15 paired constructs; deviations exclusively D1/D2/structural).

`emit` prints the generated OpenMP translation of every OpenACC construct --
the text the M5 compile-time stage would splice in.  Note the splice point
needs loop-body awareness to place the structural `END` directives after the
associated loop nest; the directive table itself does not emit them.

### Translation table

| OpenACC | OpenMP target | Notes |
| --- | --- | --- |
| `ENTER DATA CREATE(x) ASYNC(1)` | `TARGET ENTER DATA MAP(ALLOC: x)` | ASYNC dropped: target data constructs are synchronous |
| `EXIT DATA DELETE(x) ASYNC(1)` | `TARGET EXIT DATA MAP(DELETE: x)` | ASYNC dropped |
| `PARALLEL LOOP GANG VECTOR [COLLAPSE(n)] DEFAULT(PRESENT) ASYNC(1) [clauses]` | `TARGET TEAMS DISTRIBUTE PARALLEL DO [COLLAPSE(n)] [clauses]` | GANG/VECTOR map onto the teams-distribute nesting; `DEFAULT(PRESENT)`/`PRESENT(...)` implicit for mapped variables |
| `END PARALLEL LOOP` | `END TARGET TEAMS DISTRIBUTE PARALLEL DO` | (no such constructs in the unified sources yet) |
| `WAIT` | (nothing) | implicit synchronisation |
| `UPDATE HOST(x)` | `TARGET UPDATE FROM(x)` | reserved, unused so far |

Continuations are merged before parsing: ACC-style `!$ACC&` next-line
sentinels and OMP-style trailing-`&` lines, including continuation pieces
that sit under different cpp branches (`#ifdef __NVCOMPILER` splits where
the tail clause is `THREAD_LIMIT(128)` on NVHPC and something else
elsewhere).  Merged constructs therefore legitimately carry two
`THREAD_LIMIT` values; element-level clause comparison and the tuning class
absorb that.

### Findings recorded by the validator (2026-12-03)

- Latent imbalance for non-NVHPC OMP-target compilers: the per-column
  cloud-generator construct (`radiation_mcica_gpoint_lw.F90` ~line 558,
  guarded `!__NVCOMPILER` + `OMPGPU`) has no `END` directive.  The NVHPC OMP
  path bypasses it via `cloud_generator_block_omp`, so all our builds are
  unaffected, but an amdflang OMP-target build of the unified file would
  fail to compile.  Follow-up: add the guarded `END` (directive-only,
  numerics-neutral) once an amdflang OMP build is available to verify.
- The `TARGET DATA MAP(PRESENT, ALLOC: ...)` persistence wrapper is
  `__amdflang__`-only; NVHPC relies on the async enter/exit-data pattern.

## flatten_wrapper.py

Wrapper flattener for the mcica g-point solvers (requires the Loki
environment: `source /etc/ecmwf/nfs/dh2_perm_a/nams/loki-ecrad-gpu-port/loki-activate`).

```
python3 tools/s2s/flatten_wrapper.py validate \
    radiation/radiation_mcica_gpoint_lw.F90 radiation/radiation_mcica_gpoint_sw.F90
```

Generates the explicit-shape `_impl` interface of the derived-type entry
wrappers -- subroutine head and declarations plus the two dispatch calls --
and validates the generated text structurally against the hand-written
implementations (argument order, and each declaration parsed into
`(kind, intent, optional, name, dims)` tuples so the hand code's
statement-grouping style does not matter).  Mechanical parts are derived
with Loki: argument order and member expressions from the wrapper's actual
call sites (`FindNodes(CallStatement)`), pass-through dummies checked
against the wrapper signature.  The irreducible flattening decisions --
renames that avoid clashes (`config%n_g_lw` -> `ng`) and the
assumed-shape-to-`(ncol, nlev)` dimension templates -- live in the scoped
per-solver maps in the tool; the diff fails on any drift between wrapper,
map and implementation.

Status: validation passes for both solvers (40 dummies LW, 41 SW;
signatures and dispatch calls match the hand text).  Generate mode
additionally emits the flattened variant of the whole file -- head, dummy
declarations and dispatch calls regenerated, everything else byte for
byte -- reproducing the committed line grouping of each region (derived
from the source and cross-checked against the maps, canonical grouping as
fallback).  On the committed unified files the variant equals the source
byte for byte, and every run checks a round-trip plus two-run
determinism; the byte-agreement failure is exactly the
generated-vs-committed gate used until the hand twins are retired (M5).
The harness runs the flattener gates only when the configured Python has
Loki available (`import loki`); elsewhere they are skipped with a note.

Body rewriting (member references inside the implementation body) is out of
scope: directives live outside Loki's IR and the hand impl bodies carry
hand-tuned kernels.

## Build integration (M5, FEATURE LOKI)

`tools/s2s/CMakeLists.txt` (added by the root `FEATURE LOKI` option)
turns the generators into build-time products and ctest gates:

- A Loki-capable Python is resolved from the found Loki package: the
  package's imported `loki-transform.py` executable target lives in its
  virtual environment's `bin` directory, next to the venv Python, and the
  result is verified with `import loki` at configure time (or given
  directly as `-DLOKI_PYTHON=<path>`).
- Custom target `ecrad_s2s_generate` writes the products to
  `<build>/s2s/`: the flattened wrappers as `<unit>.F90` and the OpenMP
  variants as `<unit>.F90.omp`, both byte-equal to the committed sources.
- ctest `ecrad_s2s_generation_determinism` regenerates independently and
  requires byte identity with both the committed sources and the build
  products (the "two builds produce identical generated Fortran" gate).
- ctest `ecrad_s2s_loki_gates` runs the full equivalence harness under
  the Loki Python (flattener gates included).

Site configuration (precedent recipe: configure Loki config-only once,
then point ecrad at it):

```
module load ecbuild
cmake -S <loki-source> -B <loki-build> -DENABLE_EDITABLE=ON -DENABLE_TESTS=OFF
cmake -S <ecrad-source> -B <ecrad-build> -DENABLE_LOKI=ON \
      -Dloki_ROOT=<loki-build> ...
```

Deliberate deviation from the ecrad-gpu precedent: no
`loki-transform.py` bulk conversion and no `ecrad_loki.${PREC}` target --
a bulk conversion would reformat whole files through `fgen`, breaking the
byte-agreement gate, and would take directives through Loki IR (see the
smoke-test findings above).  The parallel target becomes relevant at
retirement, when variants are generated rather than checked.

## Non-simple region taxonomy and the retirement workplan

The splicer owns the simple regions (7 of 22 LW / 7 of 16 SW ACC
constructs); everything else stays hand owned.  The non-simple regions
fall into five shapes (line numbers as of this writing, LW =
`radiation_mcica_gpoint_lw.F90`, SW = `radiation_mcica_gpoint_sw.F90`):

- **S1 wrapped** -- the OpenMP branch holds one complete construct wrapped
  over several lines with unconditional tuning clauses:
  LW 376-382 (enter data), LW 555-560 (`THREAD_LIMIT(256)`),
  LW 1012-1023 (two EXIT DATA constructs + a `WAIT` comment),
  SW 311-318, SW 323-342.  Ownership note: the EXIT DATA + WAIT region
  carries a semantic comment (host scratch lifetime) and pairs 2 ACC
  constructs against 1 OMP construct -- keep hand owned or give the
  config per-construct segment lists.
- **S2 twin-appendage** -- the OpenMP branch head ends with `&` inside the
  guard region and the tuning clauses continue in a following
  `#ifdef __NVCOMPILER / #else` appendage, each branch wrapped in
  `#if defined(OMPGPU)` (per-compiler `THREAD_LIMIT`, sometimes
  `NUM_TEAMS(nteams)`): LW 582-596, 620-636, 767-780, 800-814, 836-849,
  867-880, 895-909, 926-939, 960-974; SW 537-552, 621-636.  The two
  THREAD_LIMIT values are measured launch-tuning decisions (e.g. the SW
  g-point-sum comment above line 757 documents the vL1d blocking
  rationale) -- they belong in a recorded tuning config, not in
  freehand text.
- **S3 twin-only** -- no `#elif` branch at all; the entire OpenMP
  construct lives in the compiler-conditional twin blocks:
  SW ~757-777.  Same tuning-config treatment as S2.
- **S4 amdflang data wrapper** -- a nested `#if defined(__amdflang__)`
  `TARGET DATA MAP(PRESENT, ALLOC: ...)` block inside the region
  (LW 355-370, SW 323-342): the recorded D3 workaround for the amdflang
  present-map semantics.  Hand owned until the compiler is retired; the
  config would carry it as an extra segment.
- **S5 cosmetic irregularities** -- e.g. SW 315-317 uses sentineled
  `!$OMP&` continuations and a double space (`ref_clear,  trans_clear`)
  where the rest of the file uses bare-`&` continuations.  Harmless, but
  byte-exact generation would either reproduce them from the recorded
  grouping or accept the canonical formatting at retirement.

Retirement workplan (the decision this inventory supports): (1) record a
tuning config whose entries carry, per construct site, the extra
`PRIVATE` list (D1) and the per-compiler tuning clauses (D2), keyed by an
ACC clause signature plus occurrence index so line drift cannot silently
remap them; (2) extend the splicer to S1/S2/S3 with the recorded
segments, keeping the mechanical clauses derived from the ACC side so
future ACC edits flow through; (3) hold the byte-agreement gate across
all regions; (4) only then decide whether the OpenMP build compiles the
generated variant (which additionally requires the parallel-target build
surgery and the numerics-touching GPU gates: paired benchmarks,
bitidentity, both backends DP+SP).  Until that decision, the hand text is
the agreement reference and the committed sources remain the single
compiled input for both backends.

## generate_omp_variant.py

Generates the OpenMP-GPU variant of a unified dual-backend source by
replacing the OpenMP lines inside *simple* backend guard regions with the
table-driven translation of their ACC construct (stdlib-only, no Loki
needed):

```
python3 tools/s2s/generate_omp_variant.py --check in.F90 out.F90
```

A region is simple when both guard branches hold only directive lines, the
OpenMP branch is a single complete directive (no continuation, no trailing
`&`) and no cpp is nested inside.  Everything else -- the D1/D2 regions
with compiler-conditional tuning continuations, the amdflang data wrapper,
multi-line constructs -- is left untouched, so the deviations stay hand
owned until their tuning config is recorded.

Self-checks via `--check`: the diff against the input is confined to
replaced regions, the construct-level pairing validator still passes on
the output, and regeneration from the output is a fixed point (the M5
determinism gate at tool level).  On the committed unified files the
result is the strongest one available: **7 of 22 (LW) / 7 of 16 (SW) ACC
constructs live in simple regions and the generated OpenMP lines reproduce
the committed hand text byte for byte** -- the output equals the input.
The splicer is the piece the M5 CMake stage will call once variants are
generated rather than checked.

## Adding a new unified source

Run `validate` on the new file; the gate is zero `MISMATCH`.  When the hand
OpenMP blocks are retired in favour of generated ones (M5), `emit` becomes
the generator and this validator becomes the regression check against the
last accepted generation.
