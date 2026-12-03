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

## 3. Backend directive policy

Stage 1 (M2): one solver source, directives switched by cpp:
`#if defined(_OPENACC) ... #elif defined(OMPGPU) ...`.
Stage 4+ (follow-up): backend-neutral layout annotations consumed by the S2S
directive backend; cpp-switch remains the fallback.

Kernel names: after M2, kernels shared by both backends carry backend-neutral
names (the `*_omp` names and the `*_acc_gpoint` aliases are dissolved).
Exception: the scalar helper library (`calc_ref_trans_*_omp`,
`adding_ica_*_omp`, `cloud_generator_omp`, ...) keeps its historical `_omp`
suffix; the names are backend-neutral and shared with the CPU solvers.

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

## 4. Compiler-workaround inventory (must survive refactors)

| Workaround | Where | Reason |
|---|---|---|
| `cloud_generator_block_omp` block variant under `#ifdef __NVCOMPILER` | `radiation_cloud_generator_acc.F90` | per-column array slices crossed with explicit-shape dummies die with `CUDA_ERROR_ILLEGAL_ADDRESS` (see README-cloud-generator-debug.md) |
| `cloud_cover_lw(jcol)+0.0_jprb` argument copy | mcica gpoint solvers | nvhpc-24.1 misassociation workaround |
| Kernel splitting of clear vs cloudy two-stream/adding | mcica gpoint solvers | VGPR pressure; see `.pre_split_l435` reference |
| 256-chunk blocking in block cloud generator | cloud generator block variant | register/scratch limit |
| `ECRAD_TL_*` tile-size defines | mcica omp solvers | tuned gang/vector widths per kernel |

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

## 6. Duplication ledger (after M2)

Dissolved by M2: the per-backend McICA g-point solver twins (4 files → 2),
the flat/gpoint wrapper duplication for GPU builds, and the 20 cpp helper
aliases.  The remaining items and their disposition:

| Item | Location | Disposition |
|---|---|---|
| CPU vs `_omp` two-stream variants with different work layouts (`calc_ref_trans_lw` column-vector vs `calc_ref_trans_lw_scalar_omp` per-cell) | `radiation_two_stream.F90` | NOT duplication: different layouts for different callers; shared `_omp` set serves CPU callers too (`radiation_adding_ica_lw`, TC). Document-only. |
| ACC-named module holding backend-neutral shared generators (`cloud_generator_omp`, `cloud_generator_block_omp`) | `radiation_cloud_generator_acc.F90` | Naming debt only; rename would touch all consumers. Document; fold into any future M3 header work. |
| Tripleclouds solvers | `radiation_tripleclouds_{lw,sw}.F90` | Already single-source (ACC directives, `!$omp simd` hints valid in both builds, 12 `__NVCOMPILER`/`_OPENACC` guards). Roll the kernel-contract checklist over them in M3. |
| Block-solver headers | `radiation_tripleclouds_{lw,sw}_block.h` | Already shared between CPU and GPU paths. |
| IFS RRTM-G host setup | `radiation_ifs_rrtm_host.F90` | Extracted in M1. |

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

Job submission pattern (GPU node): `#SBATCH --gpus-per-task=1 --qos=dg`,
submit with `ecsbatch run.sbatch`; reference logs in
`/etc/ecmwf/nfs/dh2_perm_a/nams/ecrad-dev/ecsbatch.log.*`.
