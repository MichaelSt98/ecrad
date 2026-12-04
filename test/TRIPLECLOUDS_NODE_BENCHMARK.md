# Full-node ecCKD/Tripleclouds benchmark

This is a **full-node** comparison: 128 physical CPU cores versus four A100s,
processing the same 16,960-column DP input. CPU NPROMA is **8/32**, GPU NPROMA
is **32/1024**. Both solver device batches are capped at 1024 columns.
GPU cases include both the ordinary blocked path and the existing tiled/resident
path: `ECRAD_FULL_BATCH_SIZE=32` at logical NPROMA=32, or `=1` at NPROMA=1024,
with `ECRAD_ACC_RESIDENT_FIELDS=1`. Both tiled cases execute 1024-column tiles.
Logical blocking, execution tile size and residency are reported separately.

The original parity results are **DP**. SP is the primary performance target
for subsequent work; DP remains a validation/performance cross-check. Do not
infer SP parity from the DP timings.

Build the blocked driver with NVHPC 24.5 Release and
`ECRAD_Fortran_FLAGS="-O3 -Mrecursive -DECRAD_BENCHMARK"`:

- CPU: `ECRAD_ENABLE_GPU=OFF`, `ECRAD_ENABLE_ACC=OFF`, `ENABLE_OMP=ON`.
- GPU: `ECRAD_ENABLE_GPU=ON`, `ECRAD_ENABLE_ACC=ON`, `ENABLE_OMP=OFF`,
  `ECRAD_ENABLE_NVHPC_INLINE_LIBRARY=ON`; add `-gpu=cc80` to the flags.
- Use compiler-compatible NetCDF Fortran, standalone FIAT replacements
  (`ENABLE_FIAT=OFF`), and `ENABLE_BITIDENTITY_TESTING=ON`.

The exact namelists and `results.json` of the confirmed milestone (Slurm
job 34350429, SP and DP) are committed under
`test/reproduction/tripleclouds-node/`: ecCKD/Tripleclouds, general
cloud/aerosol optics, spectral diagnostics and LW derivatives. The runner
only overrides NPROMA, warm-up and repetitions, so pass a template with a
local `directory_name`; the committed namelists record the run verbatim.

Within an **exclusive node** allocation exposing all physical CPU cores and
four GPUs, load NVHPC/NetCDF and run with Python containing NumPy/netCDF4:

```sh
ulimit -s unlimited
export OMP_STACKSIZE=256M MP_STACK_SIZE=256M
python test/benchmark_tripleclouds_node.py \
  --cpu CPU_BUILD/bin/ecrad_ifs_blocked_dp \
  --gpu GPU_BUILD/bin/ecrad_ifs_blocked_dp \
  --config CONFIG.nam --input INPUT.nc --output NEW_RESULT_DIRECTORY
```

All paths should be absolute. The output directory must not already exist.
On this platform `gpu_debug` rejects the `--exclusive` flag (`par` allows it
but has no GPUs). Request one node, one task, 128 CPUs,
`--hint=nomultithread`, four GPUs and **`--mem=0`** instead: all physical
cores, GPUs and node memory, with partition oversubscription disabled.
Verify `scontrol show job`/node allocation metadata. Record `lscpu`,
`nvidia-smi`, `nvidia-smi topo -m` and the allocation's CPU affinity.

## Method and checks

- Five process groups per case; ten iterations each, excluding iteration one
  as warm-up: **45 measured node iterations per case**.
- One OpenMP CPU process uses every physical core with `OMP_PLACES=cores`,
  `OMP_PROC_BIND=spread`, and dynamic threading disabled.
- Four independent GPU processes use disjoint contiguous input quarters and
  separate GPUs. Each has one host thread, pinned to a distinct physical core.
  GPU-local physical cores are selected from `nvidia-smi topo -m`, respecting
  `CUDA_VISIBLE_DEVICES` order; the manifest records actual IDs and topology.
- Input sharding is verified by reconstruction. This avoids relying on the
  blocked driver's column-subset options, which do not restrict its main loop.
- GPU processes synchronize before **every** iteration, outside its timer.
  Barrier files use the node-local job `TMPDIR`; never reuse a barrier directory.
- The timer uses POSIX `CLOCK_MONOTONIC`, explicitly waits for OpenACC work,
  and surrounds the blocked radiation loop including per-block transfers.
  Fortran `SYSTEM_CLOCK` does not guarantee a common epoch across processes.
- Node makespan is **latest completion minus earliest start**, not the mean of
  GPU process times. Start skew is recorded. Setup and I/O are excluded from
  this metric but included in the separate process-group end-to-end time.
- The driver reports actual CPU team size and device-execution/device-ID probes.
  The runner rejects missing cores, incorrect CPU team size or GPU assignment.
  Instrumentation must exist in the selected `_gpu` driver as well as the CPU
  source; a run missing probes or monotonic bounds is rejected, not interpreted
  using unsynchronized per-process times.
- Reconstructed GPU outputs and CPU NPROMA=32 outputs are compared with the first
  CPU NPROMA=8 output. Additional DP benchmark gates reject non-finite values,
  flux errors above `1e-5 W/m²` and derivative errors above `1e-7`. These
  supplement, rather than replace or relax, the existing CTest thresholds.
- Executable/input hashes, source revision/status, individual timings, numerical
  errors and summaries are saved in `results.json`. Keep the executables fixed
  for the entire job; mismatched before/after hashes invalidate it.

Local harness tests:

```sh
python -m unittest discover -s test -p test_benchmark_tripleclouds_node.py -v
```

This separate-process GPU benchmark does **not** validate simultaneous calls
on shared GPU objects from host threads. CPU OpenMP, GPU numerical regression,
partial-block checks and the known SP exceptions must still be reported.

## Binary integrity

The node runner fingerprints both executables and their loaded ecRad/dummy
profiling shared libraries before and after the matrix. Rebuilding a shared
library while a run is active invalidates the run even if its executable hash
does not change. Preserve these files until the runner completes.

## SP baseline and candidate checks

Use actual `ecrad_ifs_blocked_sp` binaries and `--precision sp`. Establish an
immutable GPU baseline with `--record-sp-baseline`; subsequent optimization
runs use `--gpu-reference BASELINE_DIRECTORY` instead. Source/build metadata,
the input and all executable/library hashes must be retained.

SP has known CPU/GPU shortwave differences, so its CPU/GPU flux differences
are reported rather than judged using DP's additional benchmark limits.
Shape/mask checks, finite values and non-flux metadata checks still apply.
The scientific CTest thresholds and accepted exceptions are **not changed**.
Candidate GPU outputs must additionally reproduce frozen SP GPU shard outputs
using the existing strict saved-output gates. A baseline report is not a
claim that SP has passed DP tolerances or that its known instability is fixed.

## Original/current CPU comparison

For routine SP optimization experiments, reuse the immutable baseline rather
than rerunning the CPU in every allocation:

```sh
python test/benchmark_tripleclouds_node.py \
  --gpu GPU_BUILD/bin/ecrad_ifs_blocked_sp \
  --config CONFIG --input INPUT --output NEW_RESULTS \
  --precision sp --gpu-reference FROZEN_SP_MATRIX \
  --gpu-only --tiles 256 512 1024 2048
```

This keeps logical NPROMA **32**, varies resident execution columns only,
and compares every GPU shard against frozen logical-32/tile-1024 outputs.
CPU/GPU error reports use the frozen CPU output; this does not supply a
contemporaneous CPU timing or establish a new CPU/GPU speedup. Keep the same
four-GPU topology, synchronized makespan, warm-up/sample counts and executable
and library integrity checks. Rerun CPU measurements at important milestones.
The default matrix remains unchanged when these options are omitted.

Requested execution tiles larger than a shard are capped by the driver:
for this 16,960-column/four-GPU workload, tile 8192 means **4240 active
columns per GPU**, not an 8192-column solver call. Report this distinction
and the independent internal solver batch bound. A larger bound can reduce
allocation cycles while increasing peak scratch; do not assume monotonic
performance with driver tile size.

When changing the internal 2048-column solver boundary, additionally run
`test/ifs/check_gpu_solver_batches.py` with same-precision immutable
`--baseline-build` and `--candidate-build`, `--config`, a >4096-column
`--input`, and a new `--output` directory. Defaults exercise exact 2048,
2080-column partial tails and a full-domain call in DP/SP. The ordinary
Meridian blocking matrix has only 32 columns and cannot establish this
coverage. This helper is a numerical check, not a timing benchmark.

`test/benchmark_tripleclouds_cpu_ab.py` alternates baseline/current process
order within paired full-node runs, covering CPU NPROMA 8/32 and DP/SP.
Both builds must use identical driver instrumentation; only these two files
are transplanted into the original-source worktree, not scientific code.
Run with `--baseline-source`, `--baseline-build`, `--current-build`,
`--config`, `--input` and a new `--output` directory. Optional `--precisions`
and `--blocks` allow targeted repeats. Ratios are current time / baseline time.

## Device-allocation audit

### File-specific register-cap experiments

NVHPC GPU builds accept opt-in CMake cache strings
`ECRAD_TRIPLECLOUDS_SW_MAXREGCOUNT` and
`ECRAD_TRIPLECLOUDS_LW_MAXREGCOUNT` (32..255, empty by default).
They append `-gpu=maxregcount:N` only to the corresponding Tripleclouds
translation unit, affecting its kernels and device routines, not every file.
Makefile builds accept the same variable names. Keep uncapped immutable
controls, use separate candidate builds, and inspect compiler register/spill
reports as well as measured timing. Caps can increase local-memory traffic;
occupancy improvements alone do not justify adopting them.
The cap options must be appended **after** inline-library consumer setup,
which assigns source `COMPILE_OPTIONS`. Verify the final commands (for
example `ninja -t commands ecrad_ifs_blocked_sp`) contain the requested cap
on the actual Tripleclouds compilation, then inspect emitted register/spill
counts. A cache entry alone does not prove the compiler received the flag.

### Retained PTX

Use a separate diagnostic build with NVHPC
`-gpu=cc80,keep,lineinfo,ptxinfo`; retain one precision per audit build to avoid
retained-PTX filename collisions. Run:

```sh
python test/audit_cuda_ptx_allocations.py AUDIT_BUILD --output REPORT.json
```

This statically follows PTX calls to potential device `malloc`/`free`, records
fixed local storage separately, and lists unresolved calls. A host CUDA API
trace does not expose device-side heap allocation. Runtime branch selection
and unknown external calls still need inspection; this is not a universal
proof of allocation freedom. Inspect array-section contiguity, packing,
compiler stack/spills and runtime allocation traces together.

All optimizations must support changing model fields between radiation calls.
Do not retain input values just because an offline timing loop repeats them.
Any reusable scratch must have explicit caller/context ownership and resizing,
queue-lifetime and concurrency rules suitable for an IFS-style coupled run.

## Component attribution

Use a **separate** GPU build with `ENABLE_NVTX=ON`; leave it OFF for performance
samples. Existing coarse NVTX ranges add synchronization, so attribution must
not be mixed into the production timing table. New nested ranges add no waits
and compile to no calls when NVTX is disabled.

Within the same full-node allocation, using a completed matrix directory:

```sh
python test/profile_tripleclouds_components.py \
  --binary NVTX_BUILD/bin/ecrad_ifs_blocked_dp \
  --baseline COMPLETED_MATRIX_DIRECTORY --output NEW_PROFILE_DIRECTORY
```

This launches four synchronized, topology-bound GPU processes, collects one
warm-up plus three attribution iterations, checks reconstructed outputs, and
exports per-rank Nsight reports, SQLite databases and built-in NVTX summaries.
`component-costs.md`/`.json` report:

- Host inclusive elapsed time and exclusive time after subtracting nested ranges.
  These include blocking waits, not just CPU-active computation.
- Exclusive GPU kernel/copy durations assigned via CUDA API correlation to the
  innermost NVTX component, plus inclusive GPU durations in JSON.
- Costs per rank and post-warm-up iteration, averaged across ranks. Do not sum
  inclusive rows or add GPU durations to host elapsed time.
- A separate iteration-barrier range: it is outside the benchmark timer.

Stages include ecCKD preparation, SW/LW absorption, output bridges, Planck
packing/upload/interpolation/download; cloud/aerosol optics; Tripleclouds
regions/overlap, optics, adding/sweeping, derivatives, diagnostics, downloads
and host packing; and driver model refresh/gather/scatter. SW adding and
sweeping are fused and reported together rather than assigned invented costs.

Re-analyze existing exports with:

```sh
python test/nvtx_component_report.py PROFILE_DIRECTORY
python -m unittest discover -s test -p test_nvtx_component_report.py -v
```

## Focused SW component experiment

Dedicated CPU/GPU benchmark builds may additionally define
`ECRAD_SW_COMPONENT_REPLAY` (with NVTX OFF). These binaries require
`ECRAD_SW_COMPONENT_REPLAYS=1..100` and must not replace the ordinary performance
binaries. The macro repeats the complete `tc/sw/total` boundary using fixed,
real gas/cloud optics. No code is added to ordinary builds.

```sh
python test/benchmark_tripleclouds_sw_replay.py \
  --cpu REPLAY_CPU_BUILD/bin/ecrad_ifs_blocked_dp \
  --gpu REPLAY_GPU_BUILD/bin/ecrad_ifs_blocked_dp \
  --config BASE_NAMELIST --input FULL_NODE_INPUT --output NEW_DIRECTORY
```

The helper runs the full six-case matrix at replay counts 1, 3 and 5 with the
usual five process groups and one warm-up plus nine measurements. It verifies
outputs within and across replay counts and fits node makespan versus count.
`sw-component-costs.json` records the incremental SW seconds per extra solve,
adjacent slopes and fit residuals.

This measures **warmed incremental cost**, including solver-boundary transfers,
regions/overlap, allocations, diagnostics and packing. It excludes gas/cloud
optics and final surface/TOA band postprocessing. Replays reuse input caches;
the slope is not the first-call component latency or a production runtime.
Treat disagreement between adjacent slopes, negative estimates or large
residuals as evidence that the estimate is unreliable. Use both this controlled
comparison and ordinary whole-scheme timings before claiming component parity.

GPU replay builds also record direct SW intervals without NVTX. Preceding LW
work is drained before timing, and each timed SW boundary completes before its
timer stops. Reports separate first and additional solve costs, summing tiles
per rank and taking the maximum rank work per iteration. This avoids subtracting
variable gas-optics/host-staging costs, but remains a **maximum rank work**
measurement, not synchronized standalone component makespan. The replay
linearity screen rejects nonpositive adjacent slopes, adjacent ratios above
1.25, or fit residuals above 10% of one fitted solve; it is a diagnostic screen,
not a statistical confidence interval.
