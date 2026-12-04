# MI350 ecCKD + Tripleclouds OpenMP handover

## Status

The `mi350-ecckd-omp-port` branch is based on `1bd375f`. The worktree
used for these results was `/home/mstaneker/ecrad-mi350-ecckd-port`.
The integrated resident candidate is selected by
`-DECRAD_OMPGPU_ECCKD_TC` in an OpenMP GPU build. Keep it opt-in:
the milestone benchmark is validated, but the wider regression suite is
not clean. The port, baseline benchmarks, and build artifacts are kept
in separate directories.

**Resume here:** SP parity with 128 CPU cores at NPROMA 32 is the immediate
performance target. The current two-MI350P result is **72.502 ms** versus
**53.471 ms** for that CPU case and **46.981 ms** at CPU NPROMA 8. Use the
optimized build `ecckd-resident-perf` and its job **10333** matrix as the
GPU control, not the historical hybrid. DP remains a correctness gate for
adoption, not the primary tuning target. See [next work](#next-work).

### Resident candidate

- The OpenACC block algorithms supply the physics, including LW cloud
  scattering, the ordered SW/LW diagnostics and the 2048-column scratch
  bound. LW aerosol scattering retains the host fallback.
- As in the AFAR OpenMP McICA port, target kernels use plain array arguments
  for flux data and reuse the caller's device mappings. Region, overlap,
  optics and fluxes stay device-current through the solver boundary.
- ecCKD packs immutable absorption tables at model load, fuses absorption
  and SW optical-depth/SSA combination, and writes Planck and emission
  directly to their mapped destinations. General cloud optics consumes
  mapped full-stride fields, not host-packed column slices.
- The blocked driver reuses the A100 runner's `ECRAD_ACC_RESIDENT_FIELDS=1`
  switch for OMP tiled model fields and reports `OMP_SOURCE_RESIDENT`.
  It holds immutable optics tables across tiles and repeats, but refreshes
  atmospheric fields on every iteration. AFAR's driver currently uses two
  contiguous whole-model transfers per iteration rather than pitched
  input/output slices. Scratch ownership remains local and tile-bounded.
- The first AFAR Release build linked but pilot job 10321 aborted in both
  precisions on a null-host-pointer transfer. The candidate now passes
  mapped placeholders instead of absent explicit-shape arrays to the LW
  gas and absorption-only cloud kernels. Later resident SP/DP benchmark
  and smoke runs complete with those corrections.
- The first device-flux block tests also faulted inside kernels containing
  absent optional diagnostics. Packing now dispatches those diagnostics
  on the host and passes only present, mapped arrays to target kernels.
  All four SP/DP block tests passed with mandatory offload in job 10325.
- A partial-tile pilot found AFAR registering a table's enclosing config
  component before the IFS mapped the whole object. Persistent optics
  mappings now pass flat, explicit-shape arrays and map only their payloads,
  so they do not create partially present parent objects.
- The AFAR DP CPU control passed 25/25 selected reference and cross-driver
  tests once the CTest namelists were generated. No thresholds changed.
  Log: `ecckd-resident-cpu-control-ctest.log` in the work directory.
- Ordinary NPROMA-32 runs in job 10326 completed mandatory offload in SP
  and DP. The blocked driver processed all 16,960 columns despite the
  diagnostic namelist's `iendcol=65`; the new smoke runner physically
  subsets its input. All saved fields were finite. The SP comparison with
  the controlled frozen hybrid GPU outputs had identical pressure and
  a maximum flux difference of 0.000579834 W/m². Do not compare the
  all-sky fields with the uncontrolled Debug data: cloud inputs differ.
  The ordinary runs were single-device and un-warmed, not benchmark samples.

The latest optimized build directory is
`/home/mstaneker/ecrad-afar-work/ecckd-resident-perf`. The previous resident
control is `ecckd-resident-final`. Configure with
`ECRAD_GPU_BACKEND=OMP`, both precisions, `ENABLE_BITIDENTITY_TESTING=ON`
and `ECRAD_Fortran_FLAGS="-O3 -gline-tables-only -fopenmp --offload-arch=gfx950
-DECRAD_BENCHMARK -DECRAD_OMPGPU_ECCKD_TC"`. The
`test/reproduction/tripleclouds-node/run_mi350_port.sh` runner records
the unchanged CTest comparisons and the matched 5×9 node measurements.

### CPU parity follow-up

The target is the same-node 128-core CPU time, not the old hybrid timing.
Performance tuning is **SP first**. The latest full-shard result needs to
drop from **72.50 ms** to **53.47 ms** to match CPU NPROMA 32; retain the
**46.98 ms** CPU NPROMA-8 result as the faster CPU comparison. Use
`ECRAD_MI350_PRECISIONS=sp` (and `-` for the DP CPU binary) for tuning
passes. Keep DP for regression validation before adopting changes.

ROCm trace job **10330** profiled SP on the first 8,480-column GPU shard.
Within the traced iterations, app kernel durations summed to 61.9 ms at
tile 8192; LW diagnostics used 14.3 ms and SW broadband/spectral
diagnostics 9.4/8.5 ms. The full-shard tile cut the launch count from
329 to 252 per iteration and memory-copy events from 1,299 to 1,001.
Trace overhead inflated elapsed times; use unprofiled runs to judge speed.
Trace CSV files: `/home/mstaneker/ecrad-afar-work/ecckd-profile-10330/`.

Unprofiled control job **10331** (`turin001`), using the unmodified resident
binary and 45 timed iterations per case:

| Case | SP median ms | DP median ms |
|---|---:|---:|
| 128 CPU cores, NPROMA 8 | 46.959 | 57.414 |
| 128 CPU cores, NPROMA 32 | 53.433 | 67.503 |
| Two MI350Ps, tile 8192 | 96.634 | 120.326 |
| Two MI350Ps, full-shard tile 8480 | 89.740 | 113.302 |

Results: `/home/mstaneker/ecrad-afar-work/ecckd-resident-control-10331/`.
Saved GPU fields matched job 10328 exactly at both tiles in SP and DP.

Single-rank SP runtime tuning in job **10332** did not establish a useful
runtime override. Workgroup limits 64 and 128 were noisy (default 116.0 ms,
64: 125.2 ms, 128: 110.3 ms pooled; the third 128 group was 299.0 ms).
Pinning all mappings and raising the asynchronous-copy threshold were
substantially slower. All outputs were numerically identical to the
resident reference. ROCm reported local NUMA nodes 1 and 5 for the two GPUs,
so `--rocm-local` separately tests host affinity without changing the CPU run.

On the resident control, same-node affinity A/B job **10334** found that
local rank cores `[32,160]` were slower than `[0,1]`: **97.897 vs 90.558 ms**
SP and **121.531 vs 113.724 ms** DP (27 measured samples each, full shard).
Saved fields were exact in all groups. Keep the original binding for now.

Summarize a rank trace with:

```sh
python3 test/reproduction/tripleclouds-node/summarize_mi350_trace.py \
  "$w/ecckd-profile-10330/8480.log" "$w/ecckd-profile-10330/8480"
```

The optimization lays out scratch fluxes with adjacent levels
for diagnostics, precomputes g-point lists in original order per spectral
bin, and skips the zero-source nighttime SW sweeps. The matched runner
tests tiles 8192 and 8480 by default; `ECRAD_MI350_RESIDENT_REFERENCE`
can require exact saved-field agreement against the original resident
matrix in both precisions.

Job **10333** (`turin001`), AFAR 24.3.0 Release, same protocol:

| Case | SP median ms | DP median ms |
|---|---:|---:|
| 128 CPU cores, NPROMA 8 | 46.981 | 57.480 |
| 128 CPU cores, NPROMA 32 | 53.471 | 67.330 |
| Two MI350Ps, tile 8192 | 78.953 | 107.617 |
| Two MI350Ps, full-shard tile 8480 | **72.502** | **101.135** |

The full-shard GPU result is 19% faster in elapsed time than the resident
control in SP and 11% faster in DP. It still takes 1.54× SP / 1.76× DP as
long as the same job's CPU NPROMA-8 run, or 1.36× SP / 1.50× DP as long as
the CPU NPROMA-32 run. All saved GPU fields matched the
original resident exactly in both precisions, both tile sizes and all
process groups. CTest stayed at 86/102 with the same failing cases and
unchanged tolerances. Results, traces and CTest log:
`/home/mstaneker/ecrad-afar-work/ecckd-resident-perf-10333/`.

The candidate's SP full-shard trace reduced total kernel duration from
60.67 to 41.82 ms; flux diagnostics plus transpose now take about 12.83 ms
versus 32.26 ms for the previous diagnostics. Copy duration stayed near
14 ms. Workgroup tuning is still relevant, but target the new kernels or
test a cache-blocked no-transpose variant; the original hot kernels are
no longer representative.

### Half-shard scaling diagnostic

The parity target remains 16,960 columns on **two** MI350Ps versus 128
CPU cores. To measure how the existing SP build responds to less work
per GPU, rerun the full domain and both disjoint 8,480-column halves on
the same node. Each half uses both GPUs, so each GPU processes 4,240
columns. Request tile 4256 (133 blocks of logical NPROMA 32); the driver
caps it to the actual shard size. Keep the 2048-column internal solver
bound, original rank binding, and five groups of nine measured iterations
after warm-up. Measure CPU NPROMA 8 and 32 at each size as well.

Stitch each half-run's two GPU outputs in column order and require exact
agreement with the matching job 10333 rank output. The two half-runs
cover the original domain, but are **not** a four-GPU timing: they cannot
measure concurrent host or device contention across four ranks.

Job **10337** confirmed that `turin001` exposes two AMD Instinct MI350Ps
(`gfx950`). With the unchanged job 10333 SP binary:

| Domain | Columns per GPU | 128 CPU cores, NPROMA 8 | 128 CPU cores, NPROMA 32 | Two MI350Ps |
|---|---:|---:|---:|---:|
| Full (16,960 columns) | 8,480 | 47.016 ms | 53.461 ms | 81.920 ms |
| First half (8,480 columns) | 4,240 | 24.307 ms | 31.286 ms | 41.461 ms |
| Second half (8,480 columns) | 4,240 | 24.821 ms | 31.979 ms | 40.864 ms |

Halving the work per GPU cut elapsed time by about 50% against the
same-job full run. The latter was slower than job 10333 (72.502 ms);
do not use the cross-job ratio as the scaling result or replace the
optimization control. Full and stitched half-domain GPU outputs matched
job 10333 exactly in all five groups. Results and device inventory:
`/home/mstaneker/ecrad-afar-work/ecckd-half-columns-10337/`.

### ROCm kernel and transfer follow-up

Job **10336** profiled one full 8,480-column rank on `turin001` with
`rocprofv3` under AFAR 24.3.0. All nine trace/counter output files matched
the corresponding job 10333 saved fields exactly. Raw files:
`/home/mstaneker/ecrad-afar-work/ecckd-rocprof-10336/`.

| Sum of traced event durations per warmed iteration | SP ms | DP ms |
|---|---:|---:|
| All kernels (272 dispatches) | 41.77 | 60.22 |
| Memory copies (1,078 events) | 13.82 | 21.97 |
| SW adding and sweep | 4.18 | 7.21 |
| ecCKD absorption, both bands | 4.32 | 6.59 |
| LW cloud optical properties | 3.92 | 5.32 |
| Flux layout transposes alone | 5.32 | 9.18 |

- Vector L1→L2 traffic estimates from `TCP_TCC_READ_REQ` and
  `TCP_TCC_WRITE_REQ` confirm the SP diagnostics improvement:
  about **198 GB per shard** before, **33 GB** after, or **43 GB** including
  the new transposes. The ratio of forwarded requests to
  `TCP_TOTAL_CACHE_ACCESSES` fell from 98% to 26% for SW broadband.
  These are summed cache transactions, **not HBM bytes**.
- The unprofiled benchmark's per-rank timed work outside the
  `run_radiation_tile` call was **12.83 ms SP / 24.35 ms DP** median
  (90 warmed samples per precision), including model-buffer transfers,
  gather/scatter and driver overhead. That is the first driver cost to
  attack: transfer only the consumed input and published output fields,
  while retaining fresh input and host-visible output inside the timer.
- The DP HSA trace shows approximately 497 synchronous signal waits
  and only six host-memory lock calls per warmed iteration. The waits
  include normal device execution and probe overhead; their duration is
  not an additive host penalty. Investigate launch/data lifetime only
  with an unprofiled A/B. Do not retry pinning every mapped buffer.
- For kernel work, prioritize the DP SW sweep and reducing transpose
  traffic by using scratch layout and kernel-specific workgroup sizes.
  Absorption and LW cloud optics are the next large compute kernels.

Basic trace reproduction (one rank on an allocated node with the AFAR
environment from below):

```sh
s="$w/ecckd-resident-perf-10333/dp"
OMP_TARGET_OFFLOAD=MANDATORY OMP_NUM_THREADS=1 ROCR_VISIBLE_DEVICES=0 \
ECRAD_ACC_RESIDENT_FIELDS=1 ECRAD_FULL_BATCH_SIZE=265 \
  rocprofv3 --kernel-trace --memory-copy-trace --scratch-memory-trace -f csv \
  -d dp-trace -- "$w/ecckd-resident-perf/bin/ecrad_ifs_blocked_dp" \
  "$s/gpu-nproma-32-tile-8480-resident.nam" "$s/input-gpu-0.nc" dp-trace.nc \
  > dp-trace.log 2>&1
python3 test/reproduction/tripleclouds-node/summarize_mi350_trace.py dp-trace.log dp-trace
```

### Completed MI350P node matrix

Job **10328**, `turin001`, AFAR 24.3.0 Release `-O3` / `gfx950`,
bit-identity input handling enabled. The node matrix used 16,960 columns,
8,480 per MI350P, 128 physical CPU cores, and two GPUs. Each case used
five process groups, one warm-up and nine measured node-makespan
iterations per group. No binary or radiation-library fingerprints changed.

| Case | SP median ms | DP median ms | Frozen SP hybrid median ms |
|---|---:|---:|---:|
| CPU NPROMA 8 | 46.944 | 57.345 | 55.760 |
| CPU NPROMA 32 | 53.500 | 67.410 | 63.219 |
| Two GPUs, logical NPROMA 32, tile 1536 | 124.017 | 147.586 | 2986.887 |
| Two GPUs, logical NPROMA 32, tile 8192 | **97.185** | **119.975** | 3701.402 |

SP is **24.08×** faster than the frozen hybrid at tile 1536 and **38.09×**
at tile 8192, on equivalent MI350P nodes. There is no frozen DP hybrid
measurement. The best GPU result is still **2.07× SP / 2.09× DP slower**
than the contemporaneous CPU NPROMA-8 case. The A100 result is a separate
platform/4-GPU comparison, not a same-hardware baseline.

All saved fields were finite, pressure was identical, and same-precision
GPU fields were exactly equal across all groups and both tile sizes.
Maximum saved flux errors: SP **0.000579834 W/m²** versus the frozen
hybrid, **0.000868797 W/m²** versus current CPU; DP **3.72187e-7 W/m²**
versus current CPU, passing the unchanged DP benchmark gates. SP CPU/GPU
and hybrid errors are reported, not judged with DP limits. The SP/DP
65-column resident tests also completed, including the one-column tail.

Raw results: `/home/mstaneker/ecrad-afar-work/ecckd-resident-final-10328/`
(`sp/results.json`, `dp/results.json`, rank logs and NetCDF files).
Both benchmark matrices completed; the job's exit code 8 came from CTest.

**86/102** CTest checks passed. Remaining failures:
IFS GPU output handling dereferences disabled clear/direct fields in the
minimal-diagnostics case; the DP blocked mixed-SW case faults inside
RRTMG `srtm_taumol16_gpu`; and six SP IFS/blocked comparisons exceed the
unchanged 0.002 W/m² SW tolerance (maximum 0.0029907 W/m²). The standalone
minimal-diagnostics tests and the device-pack block tests passed. These
failures are not waived and the opt-in is not ready to become the default.

On this cluster, from the port worktree:

```sh
module load afar/24.3.0 netcdf/gcc/64/gcc/64/4.8.1 hdf5_18/1.8.21
w=/home/mstaneker/ecrad-afar-work
export LD_LIBRARY_PATH="$w/netcdff/lib64:$LD_LIBRARY_PATH"
srun -p MI350P_450W -N1 -n1 -c128 --exclusive -t 00:45:00 \
  bash test/reproduction/tripleclouds-node/run_mi350_port.sh \
  "$w/ecckd-resident-perf" "$w/rad4NN_inputs_2020010100_0c0.nc" \
  "$w/ecckd-cpu/bin/ecrad_ifs_blocked_sp" \
  "$w/ecckd-resident-cpu-dp/bin/ecrad_ifs_blocked_dp" \
  "$w/ecckd-resident-matrix"
```

Build the SP/DP standalone, IFS and blocked drivers and the four
`omp_tripleclouds_*_block` executables before running this command. The new
output directory must not exist. Tile 8192 means 8192+288 active columns
on each MI350P, while tile 8480 covers the full MI350P shard.

The separate baseline worktree is `/home/mstaneker/ecrad-mi350-ecckd`,
branch `mi350-ecckd-benchmark`. RRTMG work is in
`/home/mstaneker/ecrad-mi350-rrtmg`, branch `mi350-rrtmg-benchmark`.
The original `/home/mstaneker/ecrad` worktree contains unrelated untracked
user/session files and earlier MI350 reproduction guides; preserve them.

## Baseline and hardware

AFAR 24.3.0 LLVM Flang, `gfx950`, two MI350P devices, 128 physical CPU
cores, original 16,960-column input SHA-256
`214b418cccfaac72b2f772eb7a8135ac8e8f8a2719fed96764d6caef51d5cb89`.
The benchmark ran on `turin003`; the earlier benchmark ran on `turin004`.
Both are MI350 nodes. There are two GPUs per node, not the four A100s of
the upstream milestone, so each GPU shard has 8,480 columns.

SP hybrid benchmark Slurm job 10292, five groups, 1 warm-up + 9 measured:

| Case | Median ms |
|---|---:|
| CPU NPROMA 8 | 55.760 |
| CPU NPROMA 32 | 63.219 |
| OpenMP hybrid logical 32 / tile 1536 | 2986.887 |
| OpenMP hybrid logical 32 / tile 8192 | 3701.402 |

Largest saved CPU/GPU flux difference 0.0008711815 W/m²; finite-output and
metadata checks passed. SP CPU/GPU flux errors are reported rather than
enforced by the upstream benchmark runner. These timings include host
staging and do not show performance of a resident OpenMP port. They were
produced by the experimental fixes below, not pristine `1bd375f`.

Evidence: `/home/mstaneker/ecrad-afar-work/ecckd-matrix-10292/results.json`
and accompanying logs/configs/NetCDF files. Namelist uses
`test/reproduction/tripleclouds-node/milestone-34350429-sp/` with only the
data directory localized. The baseline's local runner was adapted for two
ROCR-bound GPUs and 128 physical cores, retaining node makespan and finite
checks. OpenMP has no OpenACC resident-source mode; do not label it resident.

## Historical host-staged milestones

1. `radiation/radiation_aerosol_optics.F90`: avoid AMD `present` checks
   on zero-extent LW aerosol-scattering arrays when scattering is disabled;
   retain explicit checks when enabled. The original OpenMP hybrid aborted
   in this check. Test both scattering branches and compilers before adoption.
2. `radiation/radiation_gas.F90`: enable two OpenMP loops for missing/scaled
   gases previously stopped by an older AFAR limitation. The baseline runs,
   but dedicated SP/DP gas-conversion and non-unit-range tests are needed.
3. `radiation/radiation_ecckd.F90`: experimental `calc_planck_function_omp`
   transfers table/input/output per call. It does **not** implement OpenACC
   residency and is not yet a performance optimization.
4. `test/ifs/omp_ecckd_planck.F90` and CMake test registration: isolated
   SP/DP synthetic interpolation tests, including extrapolation, fresh
   temperatures and changed table. Both passed on MI350 with mandatory
   offload, `ctest -R omp_ecckd_planck`, 2/2. Test does not replace full
   ecCKD numerical validation. The extended test also passed with
   caller-owned mappings: fresh input requires an explicit update, output
   remains device-only until requested, and host table changes are invisible
   until explicitly updated. This checks mapping reuse in isolation, not
   resident ownership of the production pipeline.
5. `radiation/radiation_ecckd_interface.F90`: experimental integration of
   the Planck routine into the OMP hybrid interface using host-staged batches
   of at most 1024 columns, followed by existing interface device upload.
   The integrated build was started but **has not been validated**. Do not
   assume a performance gain or scientifically valid output.
6. `radiation/radiation_regions.F90` and `radiation/radiation_overlap.F90`:
   OpenMP target variants of the OpenACC Tripleclouds region and overlap
   stages with caller-owned mappings. The SP/DP MI350 tests pass for gamma
   and lognormal PDFs, alpha and beta overlap, changed inputs and non-unit
   column bounds. Not yet connected to production dispatch.
7. `radiation/radiation_tripleclouds_lw.F90`: OpenMP target directives for
   clear and cloudy absorption-only longwave stages. SP/DP component tests
   pass with mandatory offload and changed inputs. The adding-up and
   sweep-down directives also compile and pass SP/DP host-versus-device
   component checks, including one clear layer, with mandatory offload.
   These checks are not a full-solver comparison. None of these stages is
   integrated into the production OpenMP solver.
8. `radiation/radiation_tripleclouds_sw.F90`: OpenMP directives for the
   shortwave optics, adding and downward sweeps are experimental. The
   combined SP/DP mandatory-offload test batch passed after the parallel
   edits; component tests cover optics, adding and column sweeps.
9. `radiation/radiation_ecckd.F90`: experimental gas-absorption OpenMP
   entry point and `test/ifs/omp_ecckd_absorption.F90`. AFAR compiled the
   module and its synthetic SP/DP mandatory-offload tests passed, including
   all four gas-concentration modes, Rayleigh and mapped-input refresh.
   A subsequent test-only finite-value assertion has not yet been rerun.
   It uses synchronous per-gas kernels, not the fused OpenACC design, and
   is not connected to production. CMake test registration was added.
10. `radiation/radiation_cloud_optics.F90`: experimental OpenMP loop
    scratch privatization and device helper declaration; build, model
    coverage, data mappings and GPU correctness remain unvalidated.
11. `radiation/radiation_ecckd_interface.F90` and
    `radiation/radiation_interface.F90`: experimental host-staged gas
    absorption integration, selected in the production interface only by
    `ECRAD_OMPGPU_ECCKD_ABSORPTION`. Default dispatch is unchanged. The
    separate SP/DP Debug opt-in build completed at
    `/home/mstaneker/ecrad-afar-work/ecckd-absorption-debug`; its output is
    `ecckd-absorption-debug-build.log`. A 65-column partial-tile comparison
    against the matching host-staged Debug baseline produced finite saved
    fields; maximum flux differences were 0.00042724609375 W/m² SP and
    2.5579538487363607e-13 W/m² DP. This is not a tolerance-based regression
    pass. Inputs, logs and outputs are `ecckd-compare-partial.nam` and
    `ecckd-compare-absorption-{sp,dp}.{log,nc}` in the work directory.
12. Experimental OpenMP LW and SW block prototypes now exist in
    `radiation_tripleclouds_lw_block.h` and `radiation_tripleclouds_sw_block.h`.
    They are separately macro-gated, not connected to production, and not
    connected to production. Both compiled in SP and DP with AFAR in
    `/home/mstaneker/ecrad-afar-work/ecckd-block-debug`; direct mandatory
    offload SP/DP block tests passed 4/4. The LW test compares with the host
    solver; the SW test compares with the same block algorithm on host and
    is not an independent science oracle. Neither covers all combinations,
    multi-batch size boundaries, or device-resident flux packing.

### Pre-residency integration notes

Before the resident dispatch described above, the OMP branch in
`radiation_interface.F90` downloaded solver inputs, and the block
experiments still packed on the host. A 65-column comparison using the
block dispatch with milestone LW cloud scattering exercised the LW host
fallback (saved LW outputs identical) and experimental SW block (maximum
saved SW flux difference 0.000142097 W/m² SP, 2.90×10⁻¹³ W/m² DP).

To connect them, port cloud flags, block scratch ownership, optics and
vertical sweeps, diagnostics and flux packing together. Maintain explicit
mapping of region/overlap arrays, batch scratch and optional flux fields;
handle non-unit ranges, partial blocks, night columns and changed inputs.
Preserve host fallbacks for unsupported LW aerosol/cloud scattering until
their device procedures are validated. Initially leave interface downloads
and uploads intact unless the full producer/consumer path has an explicit
device-current contract. See `SHORTWAVE_STABILITY_TODO.md` for existing
SP thin-layer numerical sensitivities; do not loosen tolerances.

Integrated build command was:

```sh
module load afar/24.3.0 netcdf/gcc/64/gcc/64/4.8.1 hdf5_18/1.8.21
export LD_LIBRARY_PATH=/home/mstaneker/ecrad-afar-work/netcdff/lib64:$LD_LIBRARY_PATH
cmake --build /home/mstaneker/ecrad-afar-work/ecckd-port-tests \
  --target ecrad_dp_omp_ecckd_planck ecrad_sp_omp_ecckd_planck \
  ecrad_ifs_blocked_sp --parallel 8
```

Its output is `/home/mstaneker/ecrad-afar-work/ecckd-port-integrated-build.log`.
The integrated SP/DP drivers subsequently built, and the isolated SP/DP
Planck tests passed again with mandatory MI350 offload.
An initial matching Debug hybrid-versus-integrated comparison used 65
columns of the verified benchmark input, logical block 32 and execution
tile 64, including a partial tile. All saved numeric values were finite
and masks matched. DP saved numeric fields were identical; SP shortwave
fields were identical and the largest longwave flux difference was
0.000274658203125 W/m² (maximum `lw_derivative` difference
5.662441253662109e-7). This is an observed difference, not a passed
tolerance-based regression. Evidence: `/home/mstaneker/ecrad-afar-work/`
files `ecckd-compare-partial.nam`, `ecckd-compare-*.log` and
`ecckd-compare-*.nc`. A trial with `ecrad_meridian.nc` failed because
its 13 aerosol types do not match the milestone's 12-type configuration.
The test build is Debug and has bit-identity input handling **off**; it is
not the Release benchmark build. Check the build result, rerun component
tests, then compare integrated outputs to a matching baseline with equivalent
inputs and precision. Do not compare the Debug driver directly with the
Release benchmark as though input controls or floating-point options match.

## Next work

The following are proposed experiments, **not implemented**. Batch the
first two into one SP build and node allocation where practical, but keep
the controls separable so a gain can be attributed.

1. **Compact host/device transfers.** Follow the OpenACC input/output
   contract in `driver/ecrad_ifs_driver_blocked_gpu.F90`: upload only input
   fields, including auxiliary inputs after the output slots, and download
   only published outputs. Use contiguous buffers on AFAR; avoid hundreds
   of pitched updates. Count staging, copies, gather/scatter and output
   publication inside the existing timer. Refresh inputs every iteration
   and validate the 65-column tail and exact saved fields. The SP driver
   work outside the radiation call is 12.83 ms, so this alone cannot close
   the 19.03 ms gap.
2. **Sweep internal solver batches independently of the driver tile.**
   Keep logical NPROMA 32 and tile 8480. Compare 2048-column scratch batches
   (4×2048 + 288) with a more balanced three-batch candidate (e.g.
   2880 + 2880 + 2720). Measure peak scratch and verify the batch boundary,
   short last batch and non-unit starts. OpenACC benefited from larger
   internal batches in some cases, but tile effects were not monotonic.
3. **Target individual kernels next.** Test 64/128 lanes on the SW sweep
   rather than a global runtime limit. Consider sharing identical gas-only
   SW layer coefficients between regions 1 and 4, and reducing the new
   transpose traffic. Preserve operation order and do not remove requested
   diagnostics. Avoid broad optics/sweep fusion or blanket register caps
   without new evidence; neither gave a clear gain on OpenACC.

Use the same-node 128-core CPU cases, 2×MI350P, original rank binding,
mandatory offload, controlled input and full timing protocol for adoption.
Use job 10333 for exact same-precision saved-field comparison. Keep
tolerances unchanged. Before enabling the feature by default, resolve
the 16 existing failures, then cover disabled bands, changing atmospheric
inputs, and coupled callers in both precisions.

Design references: [OpenACC measurements](ECCKD_TRIPLECLOUDS_GPU_PORT.md)
and [OpenACC experiments and caveats](ECCKD_TRIPLECLOUDS_GPU_NEXT_STEPS.md).
The OpenACC SP milestone was **45.224 ms** on four A100s versus **77.177
ms** on 128 CPU cores; each A100 processed only 4,240 columns. That is a
design reference, not a MI350P timing target. The separate
RRTMG/McICA MI350 benchmark (`MI350_BENCHMARK.md` in the
`mi350-rrtmg-benchmark` worktree) recorded **116.892 ms** GPU versus
**132.769 ms** CPU. Its targeted
cache-blocked reductions and avoidance of redundant profile stores are
useful techniques, not evidence that its GPU workload is cheaper.
