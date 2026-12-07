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

M-B additions (Tripleclouds derivation, 2026-12-04): the table now also
covers the TC-path vocabulary.  Structured data regions map clause by
clause (`DATA COPYIN/COPYOUT/CREATE/COPY/PRESENT` ->
`TARGET DATA MAP(TO:/FROM:/ALLOC:/TOFROM:/PRESENT:)`, `END DATA` ->
`END TARGET DATA`); `UPDATE HOST/DEVICE` -> `TARGET UPDATE FROM/TO`;
the bare `PARALLEL` block region -> `TARGET TEAMS` with
`NUM_GANGS(n)` -> `NUM_TEAMS(n)`; `ROUTINE [names]` ->
`DECLARE TARGET [names]` (ACC parallelism levels have no OpenMP
device-function counterpart); a nested `LOOP SEQ` is dropped (a
sequential loop inside a parallel-do iteration is sequential in OpenMP
too) while `LOOP WORKER [VECTOR]` maps to the conservative single-thread
`SIMD`; `IF` joins the kept clause set.  Anything outside this recorded
vocabulary is a hard error, never a silent rewrite.

Continuations are merged before parsing: ACC-style `!$ACC&` next-line
sentinels and OMP-style trailing-`&` lines, including continuation pieces
that sit under different cpp branches (`#ifdef __NVCOMPILER` splits where
the tail clause is `THREAD_LIMIT(128)` on NVHPC and something else
elsewhere).  Merged constructs therefore legitimately carry two
cpp-branch continuations.  Clause arguments are scanned with depth
counting, so nested parentheses (array sections inside a data list)
cannot truncate a clause -- required by the Tripleclouds data regions.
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

## Non-simple region taxonomy and the retirement workplan (EXECUTED, M-A)

The taxonomy below drove the retirement work; it is kept as the record of
what the non-simple shapes were.  The splicer owns the simple regions (7 of
20 sites in LW / 7 of 14 in SW; the remaining ACC constructs sit inside
multi-construct sites); everything else is config-mapped in
`omp_variant_config.py`.  The five shapes:

- **S1 wrapped** -- the OpenMP branch holds one complete construct wrapped
  over several lines with unconditional tuning clauses
  (LW enter-data sites, the cloud-generator `THREAD_LIMIT(256/512)` sites,
  the EXIT DATA + WAIT site, SW enter-data sites).
- **S2 twin-appendage** -- the OpenMP branch head ends with `&` inside the
  guard region and the tuning clauses continue in a following
  `#ifdef __NVCOMPILER / #else` appendage (per-compiler `THREAD_LIMIT`,
  sometimes `NUM_TEAMS(nteams)`).  The two THREAD_LIMIT values are measured
  launch-tuning decisions (e.g. the SW g-point-sum vL1d blocking comment)
  and are recorded in the config.
- **S3 twin-only** -- no `#elif` branch at all; the entire OpenMP
  construct lives in the compiler-conditional twin blocks (SW g-point sum).
- **S4 amdflang data wrapper** -- a nested `#if defined(__amdflang__)`
  `TARGET DATA MAP(PRESENT, ALLOC: ...)` block inside the region: the
  recorded D3 workaround for the amdflang present-map semantics, recorded
  verbatim inside the branch slices.
- **S5 cosmetic irregularities** -- e.g. the SW enter-data site's
  sentineled `!$OMP&` continuations and double spaces; kept verbatim in
  the config so the fixed point stays byte-exact.

Retirement workplan status (M-A, 2026-12-03): (1) the tuning config is
recorded (`omp_variant_config.py`, 13 LW + 7 SW entries); (2) the splicer
covers S1/S2/S3 plus S4/S5 verbatim, and the amdflang missing-END imbalance
is fixed in the committed sources (preprocess-diff-proven inert for every
compiler used at this site); (3) the byte-agreement gate holds across ALL
regions (`generate --check`: fixed point); (4) the OpenMP build compiles
the generated, guard-resolved variant (`resolve` mode), with the
committed reference products pinning every regeneration, and the hand
OpenMP text is then stripped from the committed sources (M-A retirement
commit, 2026-12-03).  The committed sources are now the OpenACC-only
single source of truth: the ACC and CPU builds compile them directly
(proven compiled-text-identical to the pre-retirement state), the OMP
build compiles the resolved product reconstructed from them plus the
config (proven byte-identical to the pre-retirement product).

## generate_omp_variant.py

Produces the OpenMP-GPU variant of the McICA g-point solvers from the
OpenACC side plus the recorded deviation config
(`omp_variant_config.py`; stdlib-only, no Loki needed).  Since the M-A
retirement the committed sources carry the OpenACC side only; the OpenMP
side lives in the config (recorded source slices) and in the table-driven
translation:

```
python3 tools/s2s/generate_omp_variant.py [--check] in.F90 out.F90   # in-place variant
python3 tools/s2s/generate_omp_variant.py --resolve  in.F90 out.F90  # OMP-build product
python3 tools/s2s/generate_omp_variant.py --strip    in.F90 out.F90  # retirement transform
python3 tools/s2s/generate_omp_variant.py --inventory in.F90         # site census
```

### Derived model (M-B Tripleclouds family)

The Tripleclouds sources never carried hand OpenMP text, so they use a
second backend-variant model (`cfg.MODEL`, file name -> `derived`):
resolve translates **every** ACC construct in place from the table
(hard error outside the recorded vocabulary), keeps each pure
`#if(/ifdef) _OPENACC` guard region unconditionally as the device path
(possibly nested), and drops its host `#else` branch.  Unconditional
OpenMP hints in the committed source (the `!$omp simd reduction` lines
of the per-column host path) pass through verbatim.  A negated
`_OPENACC` conditional reaching a kept block is a hard error (it would
compile host text into the device product), and so is an ACC construct
outside every region and every dropped branch.  Where the mechanical
translation is not sufficient, `cfg.DERIVED_CONFIG` records per-construct
OpenMP line slices keyed by `("head", occurrence)` with the construct's
canonical signature as the drift guard; sections start empty.  The
resolved products are byte-pinned in `tools/s2s/reference/` like the
retired-model ones; `--inventory` is the derived-model census.  Generate,
strip, check and scaffold-config are retired-model operations and refuse
derived sources.

A site is an `#if defined(_OPENACC)` region plus -- while the hand OpenMP
text still exists -- the `#elif defined(OMPGPU)` branch, any following
OpenMP-only cpp blocks (compiler-conditional tuning twins, second EXIT
DATA constructs) and the trailing `!$OMP END ...` block.  A site is
*simple* when its OpenMP side is derived from the translation alone
(pre-retirement: a single-line branch plus the bare structural END);
every other site is mapped to a config entry keyed by ACC construct
signature plus occurrence index, which records the raw source slices
(`branch`, `appendage`, `ends`, and where needed
`appendage_lead_blanks`) and a `note` with the deviation facts (classes
D1/D2/D3, structural END, WAIT-dropped).  Signature drift is a hard
error, never a silent remap; per-site pairing of the recorded OpenMP
constructs against the ACC constructs must classify with zero MISMATCH
verdicts.

Modes and their gates:

- `generate`: replaces the OpenMP side of every site -- simple sites
  from the translation, config sites from the recorded slices.  On a
  pre-retirement tree the output is byte-identical to the input (the
  config fully regenerates the hand text -- the M-A precondition, still
  checkable on any ancestor commit); on the retired committed sources
  it is a no-op and `--check` verifies classification, config pairing
  and idempotence.
- `resolve`: the backend-resolved product the OpenMP GPU build compiles
  (radiation/CMakeLists.txt swaps the two sources for it when
  `ECRAD_GPU_BACKEND=OMP`): OpenMP text unconditional at every site,
  ACC branch and backend scaffolding dropped, compiler-conditional
  tuning kept as cpp.  On a retired source the OpenMP text is
  reconstructed entirely from the translation plus the config; the
  committed references (`tools/s2s/reference/*.F90.omp`) pin the
  product byte for byte -- every regeneration, build-time or gate-time,
  must equal them, which is what keeps the OMP build's compiled text
  identical across the retirement.
- `strip`: removes the entire OpenMP side (applied once, in the M-A
  retirement commit).  Equality of the stripped source with its
  pre-retirement state under the ACC and no-backend sentinels is proven
  with `preprocess_diff.py nvfortran -- -cpp -E -Iradiation
  (-D_OPENACC | -DNOP) <pre> <post>`.
- `--scaffold-config`: prints ready-to-paste config entries extracted
  from the source slices (used once per site when the config was built;
  pre-retirement sources only).

Self-checks via `--check`: the diff against the input is confined to
site spans, the per-site pairing is clean and regeneration from the
output is a fixed point.  On the retired committed sources the site
coverage is complete: **all 20 (LW) / 14 (SW) sites classify -- 7 simple
sites each plus 13 (LW) / 7 (SW) config-mapped -- and the resolved
product equals the pre-retirement reference byte for byte**.

## g0_taumol_compare.py

G0 probe (roadmap step G0): per-element arithmetic comparison of the
taumol band twins — every `rrtm_taumolN.F90` / `srtm_taumolN.F90`
against its `_gpu` counterpart.  Statements are extracted (joined over
continuations, comments stripped), names are folded onto the
counterpart's spelling (p_/k_/z_ dummy prefixes, `tau`→`taug`,
`jlay/jlon/iplon` index renames), index tokens and redundant
parentheses are dropped, and the key is an ORDERED token sequence —
so operand order in flat addition chains (rounding-relevant) must
correspond, while the recorded g-point-leading coefficient
permutations and whole-array vs per-element forms are absorbed.

Value-preserving classes the probe absorbs (each justified in the
source comments): clamp fusion (`X=min(K,X)` and `IF (X>=K) X=K` →
fused `min`), the GPU `MOD1(x)` helper and its inlined `x - AINT(x)`
form (both bit-equal to `MOD(x, 1.0)`), the aerosol term (`ZTAUAERL`
is zero-initialised in `radiation_ifs_rrtm{,_gpu}.F90` — ecrad handles
aerosols in its own optics — so `+ P_TAUAERL` adds +0.0), CPU dead
stores (e.g. `Z_FMN2OMF`), and the GPU restructuring scaffolding
(laytrop_min/max bounds, `ixlow/ixhigh/ixc/icl/ich` gather machinery,
`fac2XX` zeroing, `1:ngN` g-vector sections).

Verdicts per band: `SEQUENCE-EQUAL`, `CPU-SUBSET (scaffold extras
only)`, `RECORDED-DEVIATION (accepted set)` — band 7's specparm forms
(pinned exact keys in `ACCEPTED_CPU_ONLY`/`ACCEPTED_GPU_ONLY`) — or
`DIFFER` (exit 1).  Wired as gate 3 of `test/common/
run_s2s_validation.sh`; see ECRAD_GPU_PORTING.md §6 for the full G0
finding.

## generate_taumol_gpu.py (+ taumol_gpu_config.py)

M-G G1 generator: emits the dual-dialect (ACC + OMP + NEC) `_gpu` twin
of a taumol band FROM the directive-free CPU unit, which stays the
single source of truth for the band's arithmetic.  Everything inside
the loop shells (branch pre-statements, g-point loop bodies) is
DERIVED at generation time (name folding, `IND0(JLAY)`-style
layer-indexed scratch -> scalar privates, `(g,index)` -> `(index,g)`
coefficient access with the layout header macro permuting storage,
output index permutation, recorded term drops such as the aerosol
`+ P_TAUAERL`); the twin's prologue, directives, cpp guards and shell
lines are RECORDED verbatim in `taumol_gpu_config.py` as byte-exact
slices extracted from the committed hand twin with content-anchored,
asserted boundaries — so the config stays self-contained when G2
retires the twins.

Gates (both must be green before any product is used):

```
python3 tools/s2s/generate_taumol_gpu.py --check ifsrrtm/rrtm_taumol1.F90
```

`--check` requires STATEMENT-SEQUENCE equality with the hand twin
(continuations joined, comments stripped, whitespace/case collapsed,
value-exact literal and relational-op normalisations — no G0 absorbed
classes apply since both sides are already in GPU form).  Second gate
(dev-time harness, `/tmp`-ephemeral today): preprocessed-text
equivalence against the twin under the build's exact DEFINES/FLAGS for
each environment (omp / acc / cpu), continuation-joined and
normalised — this covers directives and declarations as well and is
the strongest static equivalence available.  Compiling the product
requires the MATCHING build's module directory (`-I
build-tc-node-sp/radiation.sp/module` for ACC etc.): the device
attributes of the coefficient-table modules are backend-specific, and
mixing them raises spurious `default(none)` presence errors.

Products are byte-pinned in `reference/` (two-run determinism) when a
band is accepted (C2).  `--inventory` reports the signature drift
check and segment census.

G2 rollout notes (bands 2-7, 2026-12-07):

- The statement gate compares STATEMENT SEQUENCES; the pp-equivalence
  harness (`/tmp/tc_probe/pp_equiv.py`, dev-time) additionally covers
  directives and declarations per environment.  Both normalise case,
  operator/assignment/comma spacing and relational operators
  symmetrically.
- Band-6 machinery: an ig-OUTER trivial upper loop (its loop heads are
  verbatim, only the body is derived — `no_ig_head`) and a gather
  path-split INSIDE the g-point loop (recorded `headtext` between the
  ig head and the body).  Bands 12/15 share the ig-outer upper shape.
- Band-4/7 machinery: the CPU's post-ig-loop weighting block is
  emitted twice (`post_loop` own-shell, `post_inline` between the
  mixed loop's path-split and closer) with `post_mode="drop"` on the
  derived upper branches; the weighting statements are located by a
  consecutive `taug(ngs...)` scan, not hardcoded g-points.
- `replacements` records value-identical cosmetic spellings (each with
  a why in the scaffold META): band 6/7's parenthesised coldry divisor
  and absco2 sum, band 7's parenthesised specmult factors.
- `twin_ratio_form` (band 7): the CPU spells the species ratios in the
  algebraically-equal inverted form `1/(1 + rat*colo3/colh2o)`; the
  twin uses the `colh2o/speccomb` ratio form (G0 classified the two as
  an accepted equivalence deviation).  The CPU's inverted spelling
  triggers a REPRODUCIBLE nvfortran-24.5 OMP-GPU runtime corruption
  (driver aborts writing q_sat_liquid; allocator-adjacent state
  smashed; memcheck clean; bisection: the inverted specparm1 AND
  specparm_planck statements TOGETHER are the trigger), so band 7's
  four ratio clamps are generated in the twin's spelling.  This
  PRESERVES bit-identity with the incumbent GPU implementation — the
  G2-end Tier-2 campaign needs no band-7 GPU-reference regeneration.
  Lesson: for the GPU products, an algebraically-equal CPU spelling is
  NOT automatically safe — a per-band runtime proof on BOTH backends
  is mandatory before a product is accepted.
- Band 8 (scaffold3 with band-6's adjustment vocabulary plus the N2O/O3
  minors and CFC trace terms): its twin parenthesises the coldry
  divisor in the LOWER paths only (the upper paths spell it bare), so
  the parenthesising edit is recorded as branch-keyed
  `region_replacements` — applied by the emitter only to the derived
  segments of that branch — the first band where a cosmetic spelling
  is region-scoped.
- Bands 9-16 (rollout complete, 2026-12-07): band 9 reuses band-3's
  full chain machinery at the ngs8 offset plus the empirical N2O
  adjustment in all four paths (its twin parenthesises the coldry
  divisor in ALL chi_n2o statements — a band-global replacement,
  unlike band 8's branch-scoped one).  Bands 10/14 are the band-1
  shape (H2O/CO2 key species, four-fac interpolation, self+for in the
  lower only).  Band 11 adds the O2 minor term to band 10's shape.
  Band 12/15 are band-6's ig-outer trivial upper over band-3's chain
  machinery (band 15 adds the N2 minor with the 3-index ka_mn2 and
  scalen2 = colbrd*scaleminor); their CPU upper taug is only the
  aerosol term, spelled as the twin's literal 0 via a recorded
  replacement (value-exact under the G0 zero-init class).  Band 13 is
  the richest chain band: five speccombs (mco2 chain in band-7
  spelling plus a new mco chain), the band-8 CO2 adjustment with
  band-13 constants, three minors (co2/co via 3-index tables in the
  lower ig body, o3 via kb_mo3 in the upper), and the dead Z_COLCO
  scratch kept as a real device array (declared/created/zero-filled in
  the recorded verbatim — a plain rename, NOT a scratch scalar).  Band
  16 is chains over a REAL upper (band-14's absb interpolation keyed
  on colch4 — the fingerprint guess "ig-outer" was wrong; the scaffold
  derives structure from the twin, so only the META vocabulary
  mattered).  Two emitter generalisations landed, both inert for the
  committed bands 1-12 (their products byte-unchanged): the clamp
  fusion now recognises BOTH MIN argument orders (bands 15/16 spell
  `MIN(x, P_ONEMINUS)` where bands 3/9/12/13 spell
  `MIN(P_ONEMINUS, x)`), and the region shell may carry a wrapped
  directive continuation (band 13's three-line `!$ACC LOOP SEQ`
  shell).

### SW family (srtm_taumol16-29, G2 continuation)

The 14 SW twins share one CPU body shape (two `DO I_LAY` loops with
lower/upper branch blocks under a daylight guard) but split into three
twin loop organisations:

- **Class A (16, 17)**: an `i_laysolfr` column pre-loop, a COLLAPSE(2)
  lower region, a lay-sequential mixed region with inner column
  parallelism, and a cpp-split upper (`#if defined(OMPGPU)`: the
  solfr detection in its own construct plus the taug construct;
  `#else`: the ACC seq-layer variant).
- **Class B (18-25)**: restructured solfr bookkeeping — the twin
  precomputes `i_laysolfr` (`MIN(i_lay+1, k_laytrop(iplon))` logic in
  dedicated pre-loops, band-independent text) and moves the sfluxzen
  write into the lower ig body; the CPU's upper solfr detection is
  dropped.
- **Class C (26-29)**: three flat COLLAPSE(2) regions (lower / mixed
  with per-column branch / upper), no cpp split.

SW emitter classes (all config-gated; the 16 committed LW products are
byte-unchanged): the CPU layer-loop anchor and branch markers are
per-band config (`cpu_loop_anchor`, the daylight guard is skipped by
branch extraction); output permutation is generalised to 2- and
3-index outputs with the CPU's own index tokens (SW keeps the
`p_`/`k_`/`z_`/`I_` spellings, so renames are EMPTY); the ratio clamps
are NOT fused — `clamp_rewrite` spells the twin's own-statement
`x = min(p_oneminus(iplon), x)`; the ratio-modulo uses the inline
value-equal form `x - AINT(x)` (`mod1_form`) instead of the MOD1
macro; band 16's labeled `format` statements are dropped; the OMP
upper's taug construct drops the solfr line (`drop_re` pre-split
filter) while the solfr construct is emitted by a `stmts` segment
(picked branch statements inside recorded head/tail lines); and
`reflow_macro_safe` forbids line breaks inside table-macro calls —
the layout header defines the coefficient tables as cpp macros and
nvfortran expands them BEFORE the Fortran continuation join, so a
break inside `absb(...)` leaks `&` artifacts into the expanded text.
The assignment-spacing normalisation gained a `(?!=)` guard so `==`
(SW's `I_LAY == I_LAYSOLFR` comparisons) stays in one piece.

Band 17 (class A, chained in both branches) added three
generalisations: the class-A solfr construct-1 head is matched without
assuming a `PRIVATE(...)` clause (band 17 has nothing to privatise);
the bare whole-number real literals of the SW ratio blocks (`8.`,
`4.`) are suffixed `_jprb` (recorded replacement, value-equal, like
the bare `1.` class); and both statement gates treat whitespace just
inside parentheses as cosmetic (the CPU spells
`... P_FAC11(IPLON,I_LAY) ) + ...`, the twin drops the space) — the
pinned LW products are byte-unchanged.  Band 17's upper construct-2
carries the speccomb chain, so the verbatim head segment ends at the
`DO iplon` loop head instead of the first `ind0 =` line.

Bands 18-25 (class B) added the second SW scaffold: the twin
restructures the solfr bookkeeping (a `k_laytrop` column init, an
OMP-only pre-loop-2 detection construct, the detection inline in the
ACC lower and mixed-lower variants, and a flat dual-dialect upper).
The derived lower body is emitted twice from the CPU's lower branch —
with the detection dropped for the OMP variant (pre-loop-2 owns it)
and kept for the ACC variant — and the mixed region derives both
variants.  The CPUs hoist the detection's upper index into an
`I_LAY_NEXT` scratch whose store sits outside the branch slices; a
recorded value-equal replacement spells it `i_lay+1` like the twins.
Bands 23/25 (the O3 bands) restructure their upper region into a flat
COLLAPSE(3) ig-outermost constant writer that no longer follows the
CPU's loop organisation; those two-loop statements are kept as a
verbatim twin slice.  Band 22 (O2) suffixes its decimal/exponent
real literals `_jprb` (recorded replacement); the ig-loop head regex
tolerates the twins' `DO ig = 1 , ngN` spacing; both gates gained the
`if(`-spacing and `)=`-spacing normalisations (cosmetic, symmetric;
the committed products are byte-unchanged).

Bands 26-29 (class C) added the third SW scaffold: three flat
regions, no cpp guard, and NO `I_LAY_NEXT` scratch.  Bands 27/28/29
keep the solfr detection and the sfluxzen write in the upper branch
(the CPU spells both, so the derived upper body carries them; all
three regions are COLLAPSE(2) in the CPU's own loop order).  Band 26
(k_laytrop init, no detection, sfluxzen in the lower ig body) has a
COLLAPSE(3) lower region in the CPU's i_lay/iplon/ig order —
derivable — and a COLLAPSE(3) upper with ig outermost that the twin
restructured; its statements are a verbatim twin slice, as in class
B.  With these four bands the SW family is complete: all 14 SW
products are generated, pinned, and runtime-proven alongside the 16
LW products.

### Build-time generation and hand-twin retirement (M-G close-out)

At the M-G close-out the 30 hand-written `*_taumol*_gpu.F90` twins were
REMOVED from the tree.  The GPU builds now generate every product at
BUILD time: `ecrad_select_gpu_sources` (top-level `CMakeLists.txt`)
derives the band list from the pinned references in
`tools/s2s/reference/`, and each taumol unit is produced by
`generate_taumol_gpu.py --emit` into
`<build>/<dir>.<prec>/gpu_generated/<band>_gpu.F90`, with the CPU
source, the generator and `taumol_gpu_config.py` as build
dependencies.  The generated file is verified byte-identical to the
pinned `.gen` by the `ecrad_s2s_taumol_generation` test at every Tier
0, so a CPU taumol edit without the corresponding config and reference
update fails the gate AND silently changes what the GPU backend
compiles until the reference is re-pinned (deliberately: the pins are
the compile-time contract, the gate is the alarm).

Consequences for the gates: `run_s2s_taumol_check.sh` runs the
statement gate only while a hand twin exists (determinism +
reference agreement always); `g0_taumol_compare.py` reports
`TWIN RETIRED (pinned generated product)` for bands without a raw
twin instead of failing.  A taumol unit with neither a generated
product nor a hand twin is a configure-time FATAL_ERROR on GPU
builds.

## Adding a new unified source

Run `validate` on the new file; the gate is zero `MISMATCH`.  When the hand
OpenMP blocks are retired in favour of generated ones (M5), `emit` becomes
the generator and this validator becomes the regression check against the
last accepted generation.
