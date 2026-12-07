# ecRad GPU porting: kernel contract, boundary rules and S2S workflow

This document defines how the GPU ports (RRTMG+McICA, ecCKD+Tripleclouds) are
maintained so that code duplication stays minimal and hand-tuned performance is
preserved. It is the companion of the maintainable-port plan (milestones M0–M5)
and the review checklist for CPU-side changes that feed GPU paths.

Status: living document, updated per milestone. Baseline facts recorded in §5.

## 1. Principles

1. **One CPU source of truth.** The CPU code is hand-optimised and must never
   regress. GPU paths consume it; they do not fork its numerics.
2. **Specialisation is authored in machine-consumable form.** Layout, private
   policy and residency decisions live in a small, documented vocabulary
   (§2–§3), not as incidental side effects of tuning. Future source-to-source
   passes consume this vocabulary.
3. **S2S is scoped.** Development- or build-time generation covers only
   mechanical artifacts: backend directive variants, entry-point flattening,
   staging boilerplate. Solver numerics, kernel decomposition (gang/vector
   placement) and residency strategy stay hand-authored (M6 research may change
   this, gated on measured wins).
4. **Never re-apply the full-call-tree offload.** The `nams-loki-offload`
   approach (whole routine as `!$acc routine vector` inside one `data present`
   region, derived types and pointer members in device code) produced
   implicit mega-kernels and measured **~10x slower than CPU** end-to-end.
   See §6 for the census that documents this.
5. **Performance is checked at every numerics-touching milestone, not only at
   the end.** Any milestone that changes solver numerics, kernel code, or
   offload build configuration runs a paired base-vs-branch benchmark on a
   GPU node as part of its gate (`test/common/m2_benchmark.sbatch`):
   interleaved rounds with alternating order, driver-reported `Columns/s`
   (nrepeat loop only), medians compared at the plan's 0.5% regression
   tolerance. Doc-only or tooling-only milestones skip it. The final
   milestone reruns the full matrix (both backends, both precisions, plus
   the SP half-node `benchmark_gpu` harness). M1's benchmark is subsumed by
   M2's A/B run: M1 changed only host setup code, and the M2-vs-`c669b7c`
   comparison covers the aggregate — if it ever flags, bisect M1 vs M2.
   Caveat recorded: the paired script uses the small meridian input
   (launch-latency-bound; per-repeat ~0.05 s), which is sensitive to added
   launches/residency churn but not a substitute for the full-input
   half-node matrix at the final gate.
   **Important milestones additionally rerun the recorded-protocol harnesses
   and compare against the previous performance findings**: for McICA-side
   milestones (M2) the SP half-node matrix (`test/ifs/benchmark_gpu*`, 16,960
   columns, input SHA-256 `214b418cccfaac72b2f772eb7a8135ac8e8f8a2719fed96764
   d6caef51d5cb89`, retained at
   `/perm/nams/ecrad-cpu-gpu-runtime/build/perf-sp/input-full.nc`); for
   Tripleclouds milestones (M3) the full-node TC benchmark
   (`test/benchmark_tripleclouds_node.py`, DP, same input); at M5 the complete
   matrix including the pinned reference builds.  Base-vs-branch pairs are
   measured **in one allocation** with reversed group order (the recorded
   sign-flip protocol); absolute numbers are additionally compared against
   the frozen `gpu-performance-sp-matrix.json` findings
   (`report_2026_11_06.md`).  Cross-allocation ratios are never formed.

## 2. GPU kernel contract (review checklist)

Code below the solver/offload boundary MUST:

- [ ] use explicit-shape or assumed-size dummy arrays only — no derived types,
      no type members, no pointer members, no `ASSOCIATED()` in device code;
- [ ] declare every kernel loop's parallel placement explicitly
      (`gang` / `vector` / `collapse`, `seq` for vertical recurrences);
      never emit a bare `!$acc loop` without placement;
- [ ] keep private state bounded: fixed-size or g-point-sized locals only;
      no per-column local arrays that become per-lane privates;
- [ ] respect the residency discipline: async queue `1`, `wait` before host
      reads, packing written to contiguous destinations;
- [ ] carry NVHPC workarounds verbatim (inventory in §4) and note the reason
      in a comment;
- [ ] support both backends (ACC and OMP) or state explicitly why not.

Concrete examples from the codebase (as extracted in M3):

- Loop placement: `tripleclouds_block_sweep_lw_acc`
  (`radiation/radiation_tc_lw_kernels.F90`) declares
  `!$acc parallel loop collapse(2)` over `(jcol, jg)` and marks every
  vertical recurrence `!$acc loop seq` — column/g-point parallelism with
  sequential level traversal; no bare loops.
- Launch-bound kernels: `tripleclouds_clear_lw_acc` uses
  `collapse(2) ... async(1)` so the clear-sky solve joins the async queue
  the orchestrator waits on.
- Explicit vector width where NVHPC would otherwise misplace an array
  assignment: the SW block kernel documents why the spectral accumulation
  needs explicit `GANG VECTOR` and scalar per-bin accumulators (deterministic
  ordering; see the comments in `tripleclouds_block_sw_acc`) — recorded in
  the §4 inventory.
- Kernel splitting for register pressure: the McICA g-point solvers keep
  clear and cloudy two-stream/adding in separate kernels (§4).
- What NOT to do: the full-call-tree offload (§7 census) put derived types
  and `ASSOCIATED()` in device code — the contract exists to prevent that
  shape.

## 3. Backend directive policy

Stage 1 (M2): one solver source, directives switched by cpp:
`#if defined(_OPENACC) ... #elif defined(OMPGPU) ...`.
Stage 4+ (follow-up): backend-neutral layout annotations consumed by the S2S
directive backend; cpp-switch remains the fallback.

Backend coverage today (corrected 2026-12-03): only the McICA g-point path
is dual-backend — the unified `radiation_mcica_gpoint_{lw,sw}.F90` carry
both ACC and OpenMP directive text.  The Tripleclouds solvers and the
extracted TC kernels (`radiation_tc_{lw,sw}_kernels.F90`, block
orchestrators) are ACC-only: zero `!$omp`/`OMPGPU` directives anywhere in
the TC path, so an OMP GPU build currently CANNOT run ecCKD+Tripleclouds
on device (the §2 checklist item "support both backends" is satisfied only
by the McICA solvers; TC derivation is roadmap M-B).  ecCKD gas optics has
no backend guards at all (single host-side source).  The RRTMG accelerator
layer lives in the build-selected `_gpu` file family with ACC/OMP dialect
twins INSIDE it (104 `_OPENACC` vs 223 `OMPGPU` guards; see §6).

Kernel names: after M2, kernels shared by both backends carry backend-neutral
names (the `*_omp` names and the `*_acc_gpoint` aliases are dissolved).
Exception: the scalar helper library (`calc_ref_trans_*_omp`,
`adding_ica_*_omp`, `cloud_generator_omp`, ...) keeps its historical `_omp`
suffix; the names are backend-neutral and shared with the CPU solvers.

M4 development-time tooling (in-repo, `tools/s2s/`, see its README):
- `translate_directives.py` -- table-driven ACC->OMP directive translator
  and validator; on the unified mcica g-point files every ACC construct
  pairs with the hand OpenMP blocks (zero mismatches; deviation classes
  D1 extra privates, D2 launch tuning, structural ENDs of the combined
  ACC loop form, the amdflang-only data wrapper).  Gate runs as ctest
  `ecrad_s2s_directive_equivalence` with a determinism check.
  Recorded finding: the non-NVHPC OMP cloud-generator construct lacks its
  `END` (unexercised; NVHPC bypasses it via `cloud_generator_block_omp`).
- `flatten_wrapper.py` -- Loki-based wrapper flattener; generated
  `_impl` signatures (40/41 dummies) and dispatch calls match the hand
  implementations structurally; body rewriting stays out of scope
  (directives outside IR, hand-tuned kernels).

S2S tooling base (M4/M5): **upstream Loki main** (`ecmwf-ifs/loki`), never a
custom offload branch from the TC experiments; project transforms live in
this repo.  Dedicated checkout for this work:
`/etc/ecmwf/nfs/dh2_perm_a/nams/loki-ecrad-gpu-port` (branch
`nams-ecrad-gpu-port` @ main `967d6308`, includes PR #692), with venv +
OMNI installed via `./install --hpc2020 --with-omni --without-dace`.
Grounding: the TC port's key Loki need — local-array promotion
(known gap in the May 2026 handover, PR #682) — has since landed on main
(`PromoteLocalArrayTransformation` commits 55d91c75 et seq.); the offload
experiment branches (`je-ecrad-offload*`) sit 137–1123 commits behind main
and contain only TMP workarounds.  Dev-time equivalence gate for any
generated artifact: `test/common/backend_equivalence_check.py` (M2).

M4 design input from the first Loki smoke tests on
`radiation_mcica_gpoint_lw.F90` (Loki main, FP frontend):

- `!$acc`/`!$omp` lines parse as `Pragma` attachments, but `fgen` (round
  trip) asserts balanced parentheses per pragma line
  (`loki/ir/pragma_utils.py:81`) and our directives span multiple lines
  (`!$ACC&` ACC-style and trailing-`&` OMP-style continuations) and are
  split by `#ifdef __NVCOMPILER` blocks.  Round trip therefore crashes.
- Running with `preprocess=True` dropped the directives entirely.
- Consequence: the S2S pipeline must handle directives OUTSIDE Loki's IR —
  either strip directives before Loki and splice after, or run per-backend
  cpp first and merge continuations into single balanced pragmas before
  parse, splitting them again on output.  This matches the M2 architecture
  (directive translation is a table-driven step on directive lines, not
  through Loki IR) and the "S2S only for mechanical artifacts" boundary.
- Precedent for the compile-time stage (M5): the benchmarking fork
  (`/perm/nams/ecrad-benchmarking/ecrad-gpu`) already wired Loki into the
  ecRad build as an ecbuild feature — `FEATURE LOKI` with
  `REQUIRED_PACKAGES "loki"`, a `LOKI_MODE` cache variable (default `scc`),
  and a parallel `ecrad_loki.${PREC}` library target built from the same
  per-directory source lists via `add_subdirectory(loki)`.  Our compile-time
  stage can adopt this wiring pattern against a plain upstream-Loki install;
  the transformation configuration itself lives in this repo.

M5 build integration (adopted, scoped): the repo carries the precedent's
option shape — `FEATURE LOKI` (default OFF here: opt-in, since normal
builds need no Loki), `REQUIRED_PACKAGES "loki"` resolved via
`-Dloki_ROOT=<configured Loki build dir>` (config-only configure of Loki
with `-DENABLE_EDITABLE=ON`, exactly as the benchmarking `build.sh` does),
plus the `LOKI_MODE` cache variable for parity.  Deliberate deviation from
the precedent's machinery: we do **not** drive `loki-transform.py` and
there is no `ecrad_loki.${PREC}` target yet.  A bulk Loki conversion would
reformat whole files through `fgen`, breaking the byte-level
generated-vs-committed agreement that is this stage's gate, and would run
the directives through Loki IR against the M2 architecture.  Instead the
build runs the repo's scoped generators directly (`tools/s2s/
CMakeLists.txt`): the Loki-capable Python is derived from the found Loki
package's imported `loki-transform.py` target (its venv `bin` directory),
the flattener and the OpenMP-variant splicer emit their products into
`<build>/s2s/` (byte-equal to the committed sources), and two ctest gates
hold the line — `ecrad_s2s_generation_determinism` (independent
regeneration must be byte-identical to the build products and the
committed sources) and `ecrad_s2s_loki_gates` (the full equivalence
harness, flattener included, under the Loki Python).  The parallel target
and `loki-transform.py` become relevant only at retirement, when variants
are generated rather than checked.

## 4. Compiler-workaround inventory (must survive refactors)

| Workaround | Where | Reason |
|---|---|---|
| `cloud_generator_block_omp` block variant under `#ifdef __NVCOMPILER` | `radiation_cloud_generator_acc.F90` | per-column array slices crossed with explicit-shape dummies die with `CUDA_ERROR_ILLEGAL_ADDRESS` (see README-cloud-generator-debug.md) |
| `cloud_cover_lw(jcol)+0.0_jprb` argument copy | mcica gpoint solvers | nvhpc-24.1 misassociation workaround |
| Kernel splitting of clear vs cloudy two-stream/adding | mcica gpoint solvers | VGPR pressure; see `.pre_split_l435` reference |
| 256-chunk blocking in block cloud generator | cloud generator block variant | register/scratch limit |
| `ECRAD_TL_*` tile-size defines | mcica omp solvers | tuned gang/vector widths per kernel |
| Explicit `GANG VECTOR` and scalar per-bin accumulators in the SW block kernel | `radiation_tc_sw_kernels.F90` (`tripleclouds_block_sw_acc`) | array assignments otherwise let NVHPC pick a slower mapping; scalar accumulators keep the direct-then-diffuse summation order deterministic |
| `!$acc loop seq` on every vertical recurrence | TC sweep/adding kernels | level traversal is a recurrence; collapsing it would serialize or spill |

## 5. Baseline record (M0)

- Worktree: `/etc/ecmwf/nfs/dh2_perm_a/nams/ecrad-gpu-maint`
  (branch `nams-gpu-maintainable`, base `ecckd-tripleclouds-gpu` @ `c669b7c`).
- Build recipes: see §7.
- **CPU ctest baseline @ `c669b7c`: 212/212 pass** (NVHPC 24.5, Release,
  DP+SP, no offload; drivers `ecrad{,_ifs,_ifs_blocked}` + nccmp references).
- CPU parity of the flat `McICA ACC` bodies vs plain `McICA`
  (`test/common/run_m1_parity.sh`, ecrad_meridian input, exact comparison):
  **FAILS** — SP max errors: flux_up_lw 16.7, flux_dn_lw 19.3,
  flux_up_sw 118.4, flux_dn_sw 193.7 W/m² (structural differences, not
  rounding; the flat bodies are a GPU-bring-up variant, e.g. they always use
  the vectorizable cloud generator and refuse LW aerosol scattering under
  `_OPENACC`). **Decision: the flat bodies are retained as the explicit CPU
  fallback of `ISolverMcICAACC` and must not be deleted**; they are marked
  in-source. GPU builds are unaffected (they delegate to the gpoint solvers).
- GPU performance reference (from the hand-off commit, do not re-derive):
  SP 45.224 ms / DP 59.217 ms full shard (1.707x / 1.799x vs 128-core CPU,
  4x A100, NVHPC 24.5, logical NPROMA 32). Internal solver batch bound 2048.
- GPU ctest sets: 8 ACC + 6 OMP targeted tests (per Nov report); run on a GPU
  node via `ecsbatch` when GPU validation is required.

### M2 gate status (updated as evidence lands)

- CPU ctest: **212/212** at the M2 tip (unified `radiation_mcica_gpoint_{lw,sw}`).
- GPU compile-only: ACC (1426 targets) and OMP builds clean on this node
  (§7 recipe).
- GPU numerics: driver runs with the meridian `mcica_acc` configuration are
  **bit-identical M2 vs base `c669b7c`, SP and DP, zero tolerance**
  (job 36241312, A100); ACC/OMP unit-test ctest sets pass on the M2 tree
  (32/32 `_acc_`, 2/2 OMP-side).
- Quick paired gate (meridian, wall time, 5 interleaved rounds,
  `test/common/m2_benchmark.sbatch`): sub-1% deltas, sign-inconsistent across
  precisions within a backend (ACC SP 0.9986, ACC DP 1.0066, OMP SP 1.0088,
  OMP DP 0.9843) — launch-bound case, adjudicated by the half-node matrix.
- Half-node recorded-protocol rerun (16,960 columns, verified input, paired
  optimized-vs-base cases in one allocation, job 36249646, 14 cases,
  0 failed): **M2 gate CLOSED**.
  - Paired ratios (five-pair sign-flip test): ACC b1024 **0.9972x (resolved
    speedup)**, ACC b8480 1.0011x (unresolved), ACC b32-w8192 **0.9983x
    (resolved speedup)**, OMP b1024 **0.9979x (resolved speedup)**, OMP b8480
    1.0009x (unresolved), OMP b32-w8192 1.0001x (unresolved), CPU b9 0.9989x
    (unresolved).  **No resolved slowdown**; all within ±0.11%.
  - Numerics: **every pair exact** (max_lw = max_sw = 0.0), consistent with
    the meridian bit-identity result.
  - Continuity vs the recorded campaign (`report_2026_11_06.md` "Unified"
    columns, different allocation — context, not a gate): all six GPU cases
    within ~±0.5% of the recorded absolute times; the meridian quick-gate's
    0.6–0.9% sign-inconsistent deltas are confirmed as launch-bound noise.

### M3 gate status (kernel extraction) — **CLOSED 2026-12-03**

- CPU ctest: **212/212** after the extraction; ACC and CPU builds clean.
- GPU numerics (job 36253913): meridian driver runs **bit-identical vs base
  (SP + DP, zero tolerance)**; ACC unit tests **32/32** — the four
  `acc_tripleclouds_*` tests exercise the extracted kernels on device.
- Full-node recorded-protocol rerun (job 36266610, 4×A100, SP, base vs
  branch, complete `test/common/m3_tc_node_validate.sbatch`): **M3 gate
  CLOSED**.
  - Bit identity: every GPU output of base and branch is **exact** vs the
    frozen reference run `ecckd-tc-sp-node-34296645` (source 7a21499, all
    cases/ranks/repeats), and the full-shard outputs are **exact** vs the
    retained milestone outputs (`ecckd-tc-device-flags-milestone-34350429-sp`,
    source a40f59a) and m2-vs-base.
  - compute-sanitizer memcheck over the resident-tile case: **CLEAN**.
  - Per-case medians, m2/base ratios (gate 0.5%): nproma-1024 0.9994,
    nproma-1024-tile-1024 0.9996, nproma-32 1.0005,
    nproma-32-tile-1024-resident 1.0007, **full-shard
    nproma-32-tile-8192-resident 1.0000** — no resolved slowdown.
  - Continuity (context, not a gate): the frozen reference at 7a21499
    predates the base c669b7c by 15 adopted performance commits, hence
    frozen 78.1 → today 53.9 ms on nproma-1024; the recorded SP full-shard
    reference (45.224 ms at a40f59a) compares to 43.986 ms today (base) and
    43.988 ms (branch) — consistent, slightly faster allocation.

### M5 tooling-layer validation (build-system rerun) — 2026-12-03

The M4/M5 commits change no compiled source, but they edit the build
system — the one coupling channel that can move flags or features
without touching Fortran.  Evidence that the channel is clean:

- All three GPU-adjacent build dirs (acc, omp, tc-node-sp) were
  reconfigured through the new root `CMakeLists.txt` and rebuilt:
  converged with **0 pending steps** and unchanged flags
  (`-acc -O3 -Mrecursive -gpu=cc80 -DECRAD_BENCHMARK` on the TC-node SP
  recipe, matching the recorded recipe exactly).
- Full-node recorded-protocol rerun with the reconfigured branch build
  (job 36278041, 4×A100, SP): **gate PASS** — every GPU output
  bit-identical vs the frozen reference `ecckd-tc-sp-node-34296645`
  *and* the pinned milestone outputs
  (`ecckd-tc-device-flags-milestone-34350429-sp`), sanitizer CLEAN,
  m2/base medians 1.0013 / 0.9965 / 1.0024 / 1.0018 / **0.9840**
  (full-shard tile-8192) — all within the 0.5% gate.  The wider spread
  vs the 36266610 run (0.9994–1.0007) is allocation-to-allocation
  variance; both runs pass with the same binaries' semantics.
- ctest: 215/215 on the CPU build, including the three S2S gates
  (`ecrad_s2s_directive_equivalence`, `ecrad_s2s_loki_gates`,
  `ecrad_s2s_generation_determinism`).

### Full-matrix campaign (both scheme paths, CPU + GPU) — 2026-12-03

Job 36299564 (4x A100 + 128 physical cores, SP, 16960 columns; medians over
8 process repeats x 10 iterations): base `c669b7c` vs the maintenance
branch, each running BOTH scheme paths on the same binaries via namelist
choice — ecCKD+Tripleclouds (frozen benchmark namelist) and
RRTMG-IFS+McICA-ACC (`test/common/full_matrix_rrtmg_mcica.nam`, the frozen
namelist with only gas model and solver names changed).  Medians in ms:

| scheme / tree | CPU8  | CPU32 | GPU-32 | GPU-32-tiled | GPU-1024 | GPU-1024-tiled | full-shard |
|---|---|---|---|---|---|---|---|
| ecCKD+TC, base      | 76.78 | 96.87 | 567.64 | 54.64 | 53.99 | 57.74 | 44.35 |
| ecCKD+TC, maint     | 76.52 | 96.68 | 566.24 | 54.38 | 54.03 | 57.72 | 42.64 |
| RRTMG+McICA, base   | 214.33 | 355.60 | 1032.45 | 118.33 | 118.93 | 122.13 | 86.32 |
| RRTMG+McICA, maint  | 214.37 | 355.18 | 1033.50 | 118.25 | 118.85 | 121.74 | 86.12 |

- Exactness (all enforced by `test/common/full_matrix_gate.py`): TC GPU
  bit-identical to the frozen SP reference for every case/rank on both
  trees; TC CPU maint-vs-base bit-identical; RRTMG+McICA maint-vs-base
  bit-identical for every case/rank/repeat; McICA tile-8192 bit-identical
  to the default NPROMA-32 GPU case (execution-tile invariance of the
  stochastic path).  TC CPU vs the frozen campaign's CPU outputs is
  RECORDED, not enforced: that reference was built from 7a21499 with a
  different CPU build recipe — only its 6 flux/derivative outputs differ
  (max 4.06 W/m2 flux_net_lw), all 7 non-flux variables exact.
- McICA seed semantics (why cross-NPROMA equality is not a gate): the
  benchmark drivers restart the McICA seed at one in each model block
  (faithful IFS emulation, `ifs_blocking.F90` / the blocked drivers), so
  cpu-nproma-8 and cpu-nproma-32 legitimately sample different cloud
  fields (observed 44 W/m2 flux_net_lw difference).  The harness gained
  an opt-in `--per-case-reference` mode for such schemes (per-case,
  per-rank repeat determinism); the TC protocol is unchanged.
- Timing gate (maint/base <= 0.5% per case): PASS on all 14 cells
  (0.9614 .. 1.0010).  Protocol note: with all-maint-after-all-base
  ordering and 5 repeats, the launch-bound gpu-nproma-32 case measured
  1.0142 on binaries bit-identical to those that measured 1.0024 (job
  36278041) and 1.0005 (36266610) — measurement variance plus node-drift
  order bias, not a code change; interleaving the base/maint pairs and 8
  repeats removed it (0.9975 in this job).
- Historical anchors: the recorded full-shard reference 45.224 ms
  (a40f59a) compares to 44.35 (base) / 42.64 (maint) here.  The earlier
  RRTMG+McICA campaign rows (159.27 / 243.62 ms CPU) came from a
  different branch with a different CPU McICA work layout; within this
  port's lineage CPU McICA is 214 / 356 ms and bit-identical between
  base and maint.  The maxreg128 row is not applicable (register-limit
  knob not present in these trees).

### M-A retirement of the hand OpenMP text (McICA g-point solvers) — 2026-12-03

The unified dual-backend sources are retired to OpenACC-only form; the
OpenMP side is now DERIVED, in four commits (Tier-0 gates only, no
campaign — every step is provably compiled-text-neutral):

1. `bbef22d` — amdflang END fix: the non-NVHPC OMP branch of the
   per-column cloud-generator loop had no END directive (NVHPC bypasses
   the block via `cloud_generator_block_omp`, so the branch was never
   compiled here).  Added under the OMPGPU guard; nvfortran preprocessed
   text proven unchanged for OMP/ACC/CPU sentinel sets
   (`tools/s2s/preprocess_diff.py`, the standing compiled-text-equality
   proof).
2. `150ec83` — full-coverage generator + recorded config:
   `generate_omp_variant.py` treats a site as the `_OPENACC` region plus
   OMP-only appendage blocks and the trailing structural END; 13 LW + 7
   SW non-simple sites are mapped in `omp_variant_config.py` (raw
   branch/appendage/END slices + D1/D2/D3 deviation notes, keyed by ACC
   signature + occurrence; drift = hard gate failure).  On the
   pre-retirement sources the generator was a byte fixed point (config +
   translator fully regenerate the hand text).
3. `7eccc2c` — build swap: OMP GPU builds
   (`ECRAD_GPU_BACKEND=OMP`) compile the two solvers from build-time
   `--resolve` products (stdlib Python custom command, no Loki);
   resolved products proven preprocess-identical to the committed
   sources under the OMP sentinel; committed reference products
   (`tools/s2s/reference/`) pin every regeneration
   (ctest `ecrad_s2s_generation_determinism`).
4. this commit — strip: the hand OpenMP text is deleted from the
   committed sources.  Proofs: stripped vs pre-strip sources
   preprocess-identical under ACC and no-backend sentinels (both files);
   resolved products regenerated FROM the stripped sources byte-equal
   the frozen references (so the OMP build text is unchanged by
   construction); build-cpu 215/215 ctest; ACC and OMP GPU builds
   compile; S2S gates reworked for the retired shape (per-site config
   pairing with zero MISMATCH, resolve pinned to references, two-run
   determinism).

Consequences: the ACC source is the single source of truth for the
McICA g-point path; future ACC edits flow to OMP through the
translation + config (a config signature mismatch is a hard error, so
edits cannot silently bypass the OMP side).  Known residual: the
`resolve` product is only compiled by the OMP backend, whose runtime
coverage is the McICA g-point path (§3); the dg-node OMP smoke run
(bitidentity pre/post) validates the runtime path.

M-A runtime validation (dg job 36328483, `test/common/
ma_omp_smoke.sbatch`, 2026-12-03): OMP unit tests 2/2 on both trees;
`ecrad_meridian.nc` through `config_mcica_acc_net` — post-M-A OMP
binaries BIT-IDENTICAL to the pre-M-A (cf9a71b) OMP binaries in BOTH
sp and dp (threshold 0).  The first submission (36326163) failed only
because the pre-M-A worktree had been configured without
`-DENABLE_SINGLE_PRECISION=ON` (the option prefix is `ENABLE_`, not
`ECRAD_ENABLE_`); sp was absent, dp was already bit-identical.  M-A is
closed: Tier-0 gates green at every commit, compiled text provably
unchanged, runtime bitidentity proven both precisions.

### M-B OMP Tripleclouds (derived TC-path products) — 2026-12-04 — **CLOSED**

The Tripleclouds path (both solver orchestrators, the extracted tc
kernels, regions/overlap, and the two-stream cell routines) now runs on
the OpenMP GPU backend from DERIVED sources; the committed sources
remain OpenACC-only (the single source of truth).  Six TC-path units are
swapped at build time (`radiation_tripleclouds_{lw,sw}.F90`,
`radiation_tc_{lw,sw}_kernels.F90`, `radiation_regions.F90`,
`radiation_overlap.F90`; `radiation_two_stream` keeps its mixed hand
model — the `_omp` cell routines predate M-B and are shared with CPU
callers).  The derived model (s2s README, "Derived model") translates
every ACC construct in place from the recorded vocabulary, keeps
`#if defined(_OPENACC)` guard regions unconditionally as the device path
and drops their host `#else` branches; unknown constructs are hard
errors.  Resolved products are byte-pinned in `tools/s2s/reference/`.

Commits (Tier-0 gated; nothing pushed): `e5c3c10` (C1: translator TC
vocabulary + derived model), `a05a42f` (C2: resolve of the six TC units
+ pinned references), `6744b59` (C3: CMake swap + `declare target` for
`calc_ref_trans_lw{,_cell_acc}`, device-called from included headers),
`d1201fd` (nested clause-argument parsing), `9f6b320` (aerosol fix
below), `0b851df` (OMP device unit tests enabled), `03317f1` (harness
device-checks made backend-agnostic), `8c9a5ce`/`208ef92`/`f669788`
(C5: campaign extension + OMP device binding/marker + `--no-resident`).

Backend corrections found by the TC validation (both classes generalise
to later milestones):

- Surface-albedo push REVERTED (`89066ac` -> `373dd7a`, mirrored into
  the pre-M-B tree as `0d6cfbb`): the host copies of `albedo`/`emission`
  are legitimately zero in the GPU interface — the device copies are
  already correct via kernel attach of the enter-data mapping — so an
  explicit push clobbered live device values (orchestrator input
  checksums: OMP albedo sum 0.0 vs ACC 1.744e3).  With the revert,
  device `albedo`/`emission` are bit-identical between backends.
- `9f6b320`: under nvfortran, `get_gas_impl`'s device path writes a
  transient copy of the assumed-shape dummy instead of the caller's
  enter-data copy of `h2o_mmr`, so the relative-humidity kernel in
  `add_aerosol_optics_omp_impl` read a zero-initialised device copy:
  `irhs` pinned at the driest RH row (max 1 vs 12), every hydrophilic
  aerosol optical property wrong — up to 37 W/m2 in
  `flux_dn_direct_sw` of the meridian case.  Fix: fill `h2o_mmr` on the
  host under nvfortran (the `IF(.false.)` target region executes on the
  host by construction) and push it with `TARGET UPDATE TO(h2o_mmr)`.
  Isolation chain: orchestrator input checksums -> full-precision
  stream dumps of the solver inputs (only aerosol-modified arrays
  diverged) -> aerosols-off control BIT-IDENTICAL end to end (proving
  translation, staging and the host round trip correct) ->
  wrapper-intermediate dumps pinpointing `h2o_mmr`/`irhs`.  After the
  fix all aerosol intermediates and all 27 flux outputs are
  bit-identical to ACC in DP.
- Campaign-gate divergence: build-configuration mismatch, not a
  translation defect.  The OMP node build was configured without
  `ENABLE_BITIDENTITY_TESTING`, so the driver's BITIDENTITY-gated
  standalone-inputs workaround (input effective radii, input cloud
  overlap, controlled per-column McICA seeds) was active on the
  ACC/reference side only.  Instrumented blocked-driver run (job
  36657317): `PRESENT(pre_liq/pre_ice)` = (1,1) on ACC vs (0,0) on OMP;
  every optics-kernel input bit-identical; ice effective radii differ
  at 934/970 cloudy points (up to 3.9e-5) because OMP computes the IFS
  parameterisation on device while ACC copies input values.  With the
  flag enabled on the OMP build (`-DENABLE_BITIDENTITY_TESTING=ON` —
  REQUIRED for every GPU node build) the 512-column blocked-driver pair
  drops from 4.06 W/m2 (`flux_net_lw`) to 1.7e-4 — the established SP
  backend pair noise floor (meridian smoke 1.22e-4).  Why earlier gates
  missed it: the meridian smoke runs the standalone driver (no IFS
  parameterisation layer), and the campaign's CPU rule compares the
  same `build-cpu-omp-sp` binary against itself.  That CPU build also
  lacks the flag; harmless for the current gate (CPU families are
  same-binary), recorded as a follow-up for future CPU/GPU cross
  checks.
- `OMP_TARGET_OFFLOAD=DISABLED` on dg is NOT a valid host-execution
  proxy for cross-backend comparison; only device-vs-device counts.

M-B gate evidence (dg):

- Smoke (`test/common/mb_omp_tc_smoke.sbatch`, job 36611404, fail=0):
  McICA OMP post-M-B vs pre-M-B BIT-IDENTICAL in sp and dp (threshold 0;
  the TC derivation must not touch McICA); ecCKD+TC meridian: OMP-DP
  within 1e-9 of ACC-DP AND within 1e-10 of the committed CPU reference;
  OMP-SP within 1e-3 of ACC-SP (observed pair maxima 1.22e-4 fluxes,
  1.9e-6 rest).  The SP CPU-reference anchor is informational: the
  committed reference is a CPU-DP run and ACC-SP deviates from it
  identically (flux_dn_sw_clear 8.8e-3), so no global nccmp level can
  gate SP; the OMP-vs-ACC pair check is the SP gate.
- OMP device unit tests (enabled for OMP in `test/ifs`; harness
  device-checks made backend-agnostic in `03317f1`): 19/32 pass,
  `flux_ranges` now green in both precisions.  The three TC harness
  mismatches are the known artifacts where inert ACC directives change
  the comparison partner; the further twelve (ecckd tables/Planck,
  general cloud interface/tables, gas metadata, tripleclouds_regions,
  sp clear-lw) are recorded as harness-side follow-up: the kernels they
  cover are validated end to end by the bit-identical McICA runs and
  the tolerance-green TC runs in both precisions.
- Full-matrix campaign (extended `test/common/full_matrix_validate.sbatch`):
  first full run (job 36659808) — every exactness rule green: 472/472
  `exact:` comparisons (tc-vs-frozen bit-exact x320 across 4 GPUs x 8
  repeats; omp-tc repeat-determinism; omp-tc CPU vs maint-tc CPU;
  recorded sp baselines), and all 40 omp-tc GPU vs same-job maint-tc
  (ACC) comparisons within the 1e-3 flux tolerance with pair maxima
  2.4e-4 to 4.1e-4 (20-40x margin).  The run was failed by the
  PRE-EXISTING base-vs-maint timing-ratio rule on two ~55 ms tc GPU
  rows (1.0052, 1.0075 vs the 0.5% threshold); rerun 36670219 with
  identical binaries: all 14 timing ratios PASS (the two rows moved to
  1.0044 and 0.9994), `== DONE` — knife-edge measurement noise (the
  cross-era band for these rows is 0.96-1.008; compiled-text neutrality
  of every commit in the base->maint delta rules out code).  OMP
  timings (informational, reproduced across both runs):
  gpu-nproma-32 1413.6-1417.8 ms, gpu-nproma-1024 626.7-626.9 ms
  (launch-bound at nproma 32; ACC 565.2/54.7).

M-B is closed.  Follow-up recorded (not part of the derivation work):
a device-resident TC path without the interface's OMPGPU host round
trip (the unconditional od round-trip in the TC-LW input bridge), the
twelve unit-test harness mismatches above, `ENABLE_BITIDENTITY_TESTING`
alignment for `build-cpu-omp-sp` (matters for future CPU/GPU cross
checks, not for this gate), and OMP tile-8192/residency driver support
(M-C/M-D scope).

### M-G gas-optics GPU family (generated, hand twins retired) — 2026-12-07

All 30 gas-optics GPU products (16 LW `rrtm_taumol1-16`, 14 SW
`srtm_taumol16-29`) are GENERATED from the committed CPU sources by
`tools/s2s/generate_taumol_gpu.py` with the per-band configuration in
`tools/s2s/taumol_gpu_config.py`; the products are pinned byte-exact in
`tools/s2s/reference/*_gpu.F90.gen`.  Per-band rollout (commits
`4f43ae6`, `885c7a7`, `81ebfe1`, `8720785`, `cd13bb7`, `50e6667`,
`0d0cb71`): statement gate vs the then-existing hand twins with zero
allowances, preprocessed-text equivalence vs the hand twin in omp/acc/cpu
environments under the build flags, byte-deterministic emission, CPU-path
nvfortran compile, then a pilot-worktree swap with incremental rebuilds
of both backends.

At the close-out (commit `1b5f964`) the 30 hand twins were REMOVED and
the GPU builds now generate every product at BUILD time
(`ecrad_select_gpu_sources` -> `<build>/<dir>.<prec>/gpu_generated/`,
dependencies = CPU source + generator + config).  The pinned references
are the compile-time contract; the `ecrad_s2s_taumol_generation` ctest
re-checks determinism and byte agreement at Tier 0, a taumol unit with
neither generated product nor hand twin is a configure-time FATAL_ERROR,
and a CPU taumol edit without a config/reference update changes what the
GPU compiles until the reference is re-pinned (deliberate: the gate is
the alarm, the pin is the gate).

Methodology correction (recorded so it is not repeated): the per-band
"BIT-IDENTICAL" runtime jobs (`mg_g1_bitid.sbatch`, dg 37547509
through 37555115) ran `mb-tc-val/bisect/cfg_props.nam`, whose
`gas_model_name` is ECCKD — under ecCKD the rrtm/srtm taumol units are
never called, so those flux comparisons did not exercise the products
(they passed trivially).  The honest family-level runtime proof is
`mg_rrtmg_bitid.sbatch` (dg 37558449): RRTMG-IFS + Tripleclouds on the
512-column case (`cfg_rrtmg512.nam`, `nblocksize=512` so the whole case
is one block), hand-twin binaries vs generated-product binaries per
backend:
- `out.nc` fluxes BIT-IDENTICAL per backend (OMP and ACC), and
- the assembled gas-optics outputs in `radiative_properties.nc`
  (`od_lw`, `planck_hl`, `lw_emission`, `incoming_sw`, `od_sw`,
  `ssa_sw`, `g_sw`/asymmetry + cloud optics arrays; dims 140/16 LW,
  112/14 SW — the fingerprint that taumol ran) BIT-IDENTICAL per
  backend with zero threshold.  This closes the dynamic od/frac
  bitidentity check deferred from G0.

Known pre-existing driver quirks surfaced by the properties save (not
M-G regressions; identical on both sides of every comparison): the
blocked driver never calls `calc_saturation_wrt_liquid`, so
`q_sat_liquid` in `radiative_properties.nc` is uninitialized memory,
and with multiple blocks the properties save is last-finisher-wins
(single-block runs avoid it; ACC multi-block saves also carry a
garbage `pressure_hl` echo because the save's UPDATE HOST list does
not include it).

Tier-2 full-matrix campaign (base tree with hand twins vs maint tree
with build-time-generated products, same binaries, SP, 16960 columns,
4x A100): run 37559870 — every exactness gate green (472/472 `exact:`
comparisons: tc-vs-frozen bit-exact, rrtmg maint-vs-base
bit-identical per case/rank/repeat, repeat determinism, CPU
cross-checks) and 13 of 14 timing ratios green, failed only by the
known-noisy `tc gpu-nproma-32-tile-8192-resident` row at 1.0420
(~44 ms row; identical binaries measured 1.0046 then 0.9436 in the
M-B pair 36659808/36670219).  Rerun 37567958 with unchanged binaries:
`== DONE`, `gate: PASS (no case above 1.005)` — all 14 timing rows
green (the noisy row moved to 0.9392), all exactness gates green
again.  The run-to-run spread of that row is an order of magnitude
wider than the 0.5% threshold; the noise band is now documented in
the campaign script header.  **M-G CLOSED.**

## 6. Duplication ledger (after M2)

Dissolved by M2: the per-backend McICA g-point solver twins (4 files → 2),
the flat/gpoint wrapper duplication for GPU builds, and the 20 cpp helper
aliases.  The remaining items and their disposition:

| Item | Location | Disposition |
|---|---|---|
| CPU vs `_omp` two-stream variants with different work layouts (`calc_ref_trans_lw` column-vector vs `calc_ref_trans_lw_scalar_omp` per-cell) | `radiation_two_stream.F90` | NOT duplication: different layouts for different callers; shared `_omp` set serves CPU callers too (`radiation_adding_ica_lw`, TC). Document-only. |
| ACC-named module holding backend-neutral shared generators (`cloud_generator_omp`, `cloud_generator_block_omp`) | `radiation_cloud_generator_acc.F90` | Naming debt only; rename would touch all consumers. Document; fold into any future M3 header work. |
| Tripleclouds leaf kernels | `radiation_tc_{lw,sw}_kernels.F90` (new in M3) | Extracted verbatim from the solver modules and the retired `radiation_tripleclouds_{lw,sw}_block.h` includes; block-level orchestrators stayed in the solver modules (a kernel-library home for them would have re-created a solver→kernel dependency cycle). The four `acc_tripleclouds_*` unit tests exercise the kernels on device. |
| Block-solver headers | `radiation_tripleclouds_{lw,sw}_block.h` | Already shared between CPU and GPU paths. |
| IFS RRTM-G host setup | `radiation_ifs_rrtm_host.F90` | Extracted in M1. |
| Hand OpenMP directive text in the unified dual-backend sources (the backend twin of the ACC directives) | `radiation_mcica_gpoint_{lw,sw}.F90` | **RETIRED 2026-12-03 (M-A, §5)**: the committed sources are OpenACC-only; the OpenMP side is derived at build time from the table-driven translation plus the recorded deviation config (`tools/s2s/omp_variant_config.py`, 13 LW + 7 SW sites; the former S1–S5 taxonomy is absorbed by the config).  Compiled-text equality is proven at every step (preprocess_diff sentinel proofs; resolved products pinned byte-for-byte to the committed references in `tools/s2s/reference/`, ctest `ecrad_s2s_generation_determinism` + reworked `ecrad_s2s_directive_equivalence`). |
| Hand OpenMP directive text in the RRTMG `_gpu` family (same twin class as the McICA files) | `ifsrrtm/*_gpu.F90` (30 files) | Quantified 2026-12-03: 223 `OMPGPU` vs 104 `_OPENACC` guards.  Disposition: dissolved by M-G (the generator emits dual-dialect GPU text from the CPU source), NOT translated in place — deriving these guards separately (the old "M-E") would be throwaway work. |
| CPU vs `_gpu` taumol routine bodies (layout twins: different loop organisation, identical per-element arithmetic) | `ifsrrtm/{rrtm_taumol1..16, srtm_taumol16..29}{,_gpu}.F90` | **G0 PROBED (2026-12-03, all 30 band pairs, `tools/s2s/g0_taumol_compare.py`, gate 3 of `run_s2s_validation.sh`)**: 14 SW bands statement-for-statement SEQUENCE-EQUAL; 15 LW bands clean with GPU-only residuals confined to the recorded restructuring scaffolding (laytrop_min/max bounds, `ixlow/ixhigh/ixc/icl/ich` gather machinery, `fac2XX` zeroing, g-vector `1:ngN` sections, dead CPU stores like `Z_FMN2OMF`); ONE recorded arithmetic deviation, `rrtm_taumol7`: at 4 sites (`specparm`, `specparm1`, `specparm_mco2`, `specparm_planck`) the CPU computes `1/(1 + (rat/h2o)*o3)` (the division form is commented out in the CPU source) while the hand `_gpu` family uses `colh2o/speccomb` — mathematically equal, ulp-level different rounding.  Bit-preserving classes the probe absorbs: clamp fusion (`min`/`IF`-clamp → fused `min`), `MOD1(x) ≡ MOD(x,1.0)` (both are `x - AINT(x)`; `/1.0` and `*1.0` exact), the aerosol term (`ZTAUAERL` is zero-initialised in `radiation_ifs_rrtm{,_gpu}` — ecrad handles aerosols in its own optics — so `+ P_TAUAERL` adds +0.0), redundant parentheses and the g-point-leading coefficient permutations.  Consequence for M-G: deriving the `_gpu` family from the CPU source reproduces every band bit-exactly EXCEPT band 7's four specparm sites, which flip to the CPU form → roundoff-level taug change in band 7 only → Tier-2 revalidation with regenerated GPU references; the alternative (recording the hand family's band-7 form as config tuning to preserve bitidentity) would freeze the hand deviation into the config forever and is NOT recommended.  The probe's accepted-deviation set pins today's band-7 keys; any new arithmetic divergence fails the gate. |
| Same-module-name host wrapper swap (`radiation_ifs_rrtm` defined twice, build-selected) | `radiation/radiation_ifs_rrtm{,_gpu}.F90` | Sanctioned entry-point-level layout twin, NOT duplication; the M-G generator must preserve the swap contract (module name + public interfaces unchanged). |

## 7. Evidence: why the Loki full-call-tree port failed (census)Generated tree `ecrad-benchmarking/ecrad-build-nvhpc-gpu/loki.dp`
(branch `je-loki-offload-ecckd-tc-scc`):

| Construct | Count | Meaning |
|---|---:|---|
| `!$acc parallel` | 0 | no explicit kernel decomposition |
| `!$acc loop vector` | 40 | orphaned column loops |
| `!$acc loop seq` | 172 | inner work serialized |
| `!$acc routine vector` / `seq` | 32 / 32 | whole routines as per-lane device routines |
| `!$acc data present(...)` | 55 | includes derived types (`config`, `cloud`, `flux`, ...) |

Example: `radiation_tripleclouds_sw.scc.F90` wraps the whole solver in one
`data present(od, ..., config, single_level, cloud, flux)` region with a bare
`!$acc loop vector` over columns; `ASSOCIATED(flux%sw_dn_direct)` and derived
members are dereferenced in device code; all callee locals become per-lane
privates. End-to-end result ~10x slower than CPU (node-to-node).

Scope of this negative result (corrected 2026-12-03): the census documents
ONE approach — the precedent's single default-pipeline conversion of the
full call tree through Loki's `fgen` round trip (whose per-pragma
parentheses assertion also crashes on our multi-line directives).  It does
NOT close bulk Loki use in general: driving Loki with MULTIPLE SCOPED ENTRY
POINTS and pipelines (per-file or per-region transforms, directives handled
outside the IR as in the M2 architecture) remains an OPEN, untested
configuration — and is the intended shape for M-C's dataflow derivation.
What the ~10x number does establish is the kernel-contract boundary (§2):
whole-routine implicit offloading of the solver call tree is the wrong shape.

## 8. Build recipes (this site)

CPU (runs on login nodes):

```sh
cmake -S . -B build-cpu -G Ninja \
  -DCMAKE_MAKE_PROGRAM=/usr/local/apps/ninja/1.13.1/bin/ninja \
  -DCMAKE_C_COMPILER=/usr/local/apps/nvidia/24.5/Linux_x86_64/24.5/compilers/bin/nvc \
  -DCMAKE_Fortran_COMPILER=/usr/local/apps/nvidia/24.5/Linux_x86_64/24.5/compilers/bin/nvfortran \
  -DCMAKE_BUILD_TYPE=Release \
  -DENABLE_SINGLE_PRECISION=ON -DENABLE_BITIDENTITY_TESTING=ON \
  -DENABLE_ACC=OFF -DENABLE_OMP=OFF -DENABLE_GPU=OFF \
  -DENABLE_LARGE_FILE_SUPPORT=ON -DENABLE_RELATIVE_RPATHS=ON \
  -DNetCDF_ROOT=/usr/local/apps/netcdf4/4.9.2/NVIDIA/24.5
cmake --build build-cpu --parallel 8
ctest --test-dir build-cpu --output-on-failure
```

CPU + build-time S2S gates (M5; add to the CPU recipe): configure a
Loki package once (config-only, needs the `ecbuild` module), then point
ecrad at it — the resolved `LOKI_PYTHON` comes from the Loki venv:

```sh
source /etc/ecmwf/nfs/dh2_perm_a/nams/loki-ecrad-gpu-port/loki-activate
module load ecbuild
cmake -S /etc/ecmwf/nfs/dh2_perm_a/nams/loki-ecrad-gpu-port \
      -B /etc/ecmwf/nfs/dh2_perm_a/nams/loki-ecrad-gpu-port/build-cmake \
      -DENABLE_EDITABLE=ON -DENABLE_TESTS=OFF
# ecrad configure: add
#   -DENABLE_LOKI=ON \
#   -Dloki_ROOT=/etc/ecmwf/nfs/dh2_perm_a/nams/loki-ecrad-gpu-port/build-cmake
# products: cmake --build build-cpu --target ecrad_s2s_generate  (-> build-cpu/s2s/)
# gates: ctest --test-dir build-cpu -R s2s
```

ACC (compiles anywhere; execute on GPU node via `ecsbatch`): add
`-DENABLE_ACC=ON -DENABLE_GPU=ON` (and see existing worktree build caches,
e.g. `/perm/nams/opt/opencode-v2/ecckd-acc-build/CMakeCache.txt`).

GPU compile-only on this GPU-less node (no driver): nvfortran needs a CUDA
toolkit and queries the driver at build time; point it at the SDK's bundled
CUDA and put its bin on PATH so `nvlink` is found:

```sh
export NVHPC_CUDA_HOME=/usr/local/apps/nvidia/24.5/Linux_x86_64/24.5/cuda/12.4
export PATH=/usr/local/apps/cmake/4.2.4/bin:$NVHPC_CUDA_HOME/bin:\
/usr/local/apps/nvidia/24.5/Linux_x86_64/24.5/compilers/bin:\
/usr/local/apps/ninja/1.13.1/bin:$PATH
cmake -S . -B build-gpu-acc -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_Fortran_COMPILER=nvfortran -DENABLE_SINGLE_PRECISION=ON \
  -DENABLE_OMP=OFF -DECRAD_GPU_BACKEND=ACC \
  -DNetCDF_ROOT=/usr/local/apps/netcdf4/4.9.2/NVIDIA/24.5
cmake --build build-gpu-acc --parallel 8   # compile + device codegen only
```

Two configure gotchas (both hit in M2 validation):
- `-DENABLE_OMP=OFF` is REQUIRED for ACC builds: the OMP feature defaults
  ON, giving `-acc -mp` simultaneously — both sentinel families become
  active and NVHPC rejects the mixed directives. One backend per build.
- Do not put `-gpu=cc80` in `CMAKE_Fortran_FLAGS` alone: the FindOpenACC
  link test then fails (no `-acc`); pass `-acc` with it, or neither and let
  the target options supply `-acc`.

CMake must be ≥4.x for `OpenACC::OpenACC_Fortran` imported targets
(`/usr/local/apps/cmake/4.2.4/bin/cmake` here).

OMP GPU node build (M-B; the `ECRAD_GPU_BACKEND=OMP` swaps compile the
derived OMP products at build time — see §3/§5).  Recipe (also in
`/tmp`-ephemeral form as `cfg_omp_node.sh` — keep it aligned):

```sh
export NVHPC_CUDA_HOME=/usr/local/apps/nvidia/24.5/Linux_x86_64/24.5/cuda/12.4
export PATH=/usr/local/apps/cmake/4.2.4/bin:$NVHPC_CUDA_HOME/bin:\
/usr/local/apps/nvidia/24.5/Linux_x86_64/24.5/compilers/bin:\
/usr/local/apps/ninja/1.13.1/bin:$PATH
cmake -S . -B build-tc-node-omp-sp -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_Fortran_COMPILER=nvfortran \
  -DECRAD_Fortran_FLAGS="-O3 -Mrecursive -gpu=cc80 -DECRAD_BENCHMARK" \
  -DECRAD_ENABLE_GPU=ON -DECRAD_ENABLE_ACC=OFF -DECRAD_ENABLE_OMP=ON \
  -DECRAD_GPU_BACKEND=OMP \
  -DENABLE_SINGLE_PRECISION=ON -DENABLE_DOUBLE_PRECISION=OFF \
  -DENABLE_BITIDENTITY_TESTING=ON \
  -DNetCDF_ROOT=/usr/local/apps/netcdf4/4.9.2/NVIDIA/24.5
cmake --build build-tc-node-omp-sp --parallel 16
```

`-DENABLE_BITIDENTITY_TESTING=ON` is REQUIRED whenever this build is
compared against an ACC/reference build: the flag gates the blocked
driver's standalone-inputs workaround (input effective radii, cloud
overlap, per-column McICA seeds).  Without it the OMP build computes the
IFS parameterisation on device and diverges from ACC by up to 4 W/m² on
cloudy fluxes while every translated kernel is correct (M-B campaign,
job 36659808).

Job submission pattern (GPU node): `#SBATCH --gpus-per-task=1 --qos=dg`,
submit with `ecsbatch run.sbatch`; reference logs in
`/etc/ecmwf/nfs/dh2_perm_a/nams/ecrad-dev/ecsbatch.log.*`.

### Recorded-protocol half-node rerun (McICA milestones)

The previous findings live in `gpu-performance-sp-matrix.json` +
`report_2026_11_06.md` (both also retained in the campaign worktree
`/perm/nams/ecrad-cpu-gpu-runtime`, branch `nams-main-gpu-cpu-gpu-runtime`,
which holds the verified benchmark input and the reference `optimized-*`
builds).  Rerun with the identical protocol:

```sh
module load cmake ninja prgenv/nvidia nvidia/24.5 netcdf4 python3
# Bootstrap ecbuild at the location the build tool expects (once):
cmake -S . -B build/acc -G Ninja -DENABLE_TESTS=OFF -DENABLE_FIAT=OFF
# Prepare (needs numpy+xarray; a local venv is fine):
python3 test/ifs/benchmark_gpu.py prepare \
  /perm/nams/ecrad-cpu-gpu-runtime/build/perf-sp/input-full.nc \
  test/ifs/benchmark_gpu.nam
# Build branch (optimized-*) and base-tree variants (base-*) — the base
# worktree is supplied via ECRAD_BENCH_BASE_TREE:
ECRAD_BENCH_BASE_TREE=/etc/ecmwf/nfs/dh2_perm_a/nams/ecrad-gpu-maint-base \
  python3 test/ifs/benchmark_gpu_build.py \
  optimized-acc optimized-omp optimized-cpu base-acc base-omp base-cpu
# Half-node allocation (64 cores + 2 A100s), explicit case list, 5 groups:
ecsbatch --export=ALL,test/ifs/benchmark_gpu.sbatch \
  matrix-optimized-acc-b1024 matrix-base-acc-b1024 ...   # paired label list
```

`base-*` labels are additive extensions of the tracked harness (M2): the
paired comparison for milestone gates, keeping the recorded protocol intact.
The meridian quick gate (`test/common/m2_benchmark.sbatch`) complements, not
replaces, this rerun.
