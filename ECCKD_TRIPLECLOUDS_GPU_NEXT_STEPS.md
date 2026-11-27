# GPU optimization handoff: remaining opportunities

## Stopping point

Experiments are stopped. No further jobs are being launched.
Latest adopted physics/optimization source: `8900d4a`; no experimental
vector-length or register-cap default is adopted.

Fresh full-node milestone 34350429, 128 physical CPU cores versus four A100s,
NVHPC 24.5, same workload and five groups of nine post-warm-up measurements:

| Precision | CPU NPROMA 8 | GPU logical NPROMA 32, full shard | Speedup |
| --- | ---: | ---: | ---: |
| SP | 77.177 ms | 45.224 ms | 1.707x |
| DP | 106.538 ms | 59.217 ms | 1.799x |

SP is primary. Its 2x target is **38.589 ms**, leaving **6.635 ms**.
At driver tile 1536, SP is 47.625 ms (1.621x). Requested tile 8192 is
actually capped to **4240 columns per GPU**, not an 8192-column calculation.
The internal solver batch bound is 2048. This batching arrangement must be
supplied explicitly by a coupled caller; logical NPROMA remains **32**.

## Last experiment: SW recurrence vector lengths (34355798)

Only recurrence mapping changes; vertical traversal and arithmetic order
are retained. All frozen SP outputs are identical; fingerprints stable.

| Variant | NPROMA 32 / tile 1536 | NPROMA 32 / full shard |
| --- | ---: | ---: |
| Adopted baseline | 45.338 ms | 45.305 ms |
| Explicit 64 lanes | 45.258 ms | 43.580 ms |
| Explicit 128 lanes | 47.522 ms | 43.863 ms |
| Explicit 256 lanes | 46.840 ms | 45.214 ms |
| Adopted baseline repeat | 48.630 ms | 45.049 ms |

64 lanes are a promising **unadopted** candidate, not a new confirmed
CPU/GPU speedup. Explicit 128 is close in the full-shard case; tile-1536
controls drift substantially. Next acceptance gate would be alternating
paired 64/128/adopted comparisons and DP/SP validation, not a CPU rerun.
PTXAS recurrence registers are 126/106/106 for 64/128/256 lanes, with no
reported spills. Fewer lanes did not simply reduce registers.

Source: `/perm/nams/opt/opencode-v2/ecckd-tc-sw-vector-source/`.
Frozen binaries: `ecckd-tc-sp-sw-vector-build/bin/ecrad_ifs_blocked_sp-v{64,128,256}`.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-sw-vector-34355798-*/`.

## Measured guidance, not a new profile of the final code

Full-shard profile 34344213 predates adopted LW packing and device masks.
It is useful for prioritization, but refresh attribution before assigning
current percentages or adding component costs:

| Component | Approximate per-rank GPU duration |
| --- | ---: |
| SW adding/sweep | 6.34 ms |
| SW diagnostics | 4.03 ms |
| LW diagnostics | 3.36 ms |
| SW optics | 2.20 ms |
| LW clear solver / cloud optics | 1.99 / 2.07 ms |
| ecCKD LW / SW absorption | 2.11 / 1.78 ms |
| Driver model upload / download copies | 4.10 / 0.64 ms |

Host elapsed is **not CPU busy time**. In particular, the old LW “download”
range mostly waits for queued work and has no attributed GPU copy; the
Planck packing range also includes waits. Removing/moving waits alone is
not a saving. Inclusive host ranges and GPU durations must not be added.
The pathological host mask transpose has already been removed.

## Prioritized experiments and GPU weaknesses

1. **Finish the recurrence mapping investigation.**
   Validate 64 lanes against both explicit 128 and the adopted mapping.
   Profile occupancy, eligible warps, memory stalls and tail load balance.
   Only then test a *targeted* register-cap combination. A file-wide cap
   also changes unrelated kernels and can introduce spills.

2. **Improve diagnostics memory access without changing sum order.**
   Flux profiles are g-point-contiguous, whereas a diagnostic lane sums
   g-points serially for one level: the layout and ownership are mismatched.
   Try small on-chip transpose/load tiles, followed by the exact original
   serial sums. Avoid a full-profile global transpose unless its extra
   traffic/storage demonstrably pays. Ordered per-bin g-point index lists
   could avoid scanning every g-point for each spectral bin.
   LW scalar-bin kernel splitting alone was slower; do not repeat it unchanged.

3. **Reduce recurrence live state and redundant work.**
   Inspect fixed-size region vectors and 3x3 overlap operations for compiler
   temporaries, scalar replacement and shorter live ranges. Preserve grouping
   and operation order. SW regions 1 and 4 use identical gas-only layer optics:
   test computing those coefficients once rather than calling the same
   scalar optics routine twice. Reducing storage from four optical regions
   to three is a larger interface/layout change and needs separate validation.

4. **Measure and specialize nighttime / fully clear columns.**
   First measure their abundance. SW optics already avoids nighttime math,
   but adding/sweep still traverses those columns. A production-only zero-flux
   path or compacted daytime list could avoid work; preserve cloud-cover and
   any requested optical diagnostics. Fully clear columns might use an
   independent clear recurrence, avoiding three-region machinery.
   Compaction, dispatch and scatter costs must be included.

5. **Reuse scratch with explicit ownership, starting within one call.**
   Solver batches still allocate/map/release many full-profile arrays.
   Try capacity-based reuse across internal batches before changing public
   interfaces. A later coupled context could own scratch and driver radiation
   objects across calls. Define resizing, lower bounds, queue completion,
   destruction and independent-context concurrency explicitly.
   Reuse *storage*, never unchanged atmospheric values.
   Trace allocations first: warm device pools can hide physical allocation,
   and current staging cost is much smaller than the already-fixed transpose.

6. **Reduce driver descriptor/staging and transfer overhead.**
   IFS-style calls rebuild/map several radiation data objects. Investigate
   caller-owned capacity, redundant descriptor updates and packing passes.
   Consider reusable pinned, topology-local staging and consolidated transfers.
   Double buffering could overlap transfer/compute, but needs explicit input
   snapshots and events. Inputs must still update each radiation call.
   Device-resident coupled-input timings are a separate scenario, not grounds
   to omit uploads from the current host-input benchmark.

7. **Tune LW clear solver and device-call boundaries selectively.**
   It previously used 146 registers/thread. Inspect call ABI/live temporaries
   before forcing lower limits; LW cap 128 introduced spills and no convincing
   end-to-end gain. Inlining or specialization might help, but preserve the
   historical array scattering/thin-layer formulas, not a different scalar
   approximation. Avoid fast-math changes as an unexplained “optimization.”

8. **Check optional-output and deployment-specific paths separately.**
   Avoid diagnostics that a real caller does not request, but the primary
   benchmark deliberately requests substantial spectral/clear/derivative
   output. Disabling it changes the workload and is not a 2x result on the
   existing target. Likewise, additional solvers, host-thread concurrency and
   different coupled block sizes need their own measurements.

## Do not repeat without a new rationale

- SW optics/adding fusion removed `rd` but exceeded 200 registers/thread and
  did not improve timing, even after confirmed helper inlining.
- LW source-weighting fusion gave only a marginal timing difference.
- LW scalar-bin splitting was slower; SW's successful split is not universal.
- SW file-wide caps 88/96/128 gave no useful gain; 64/80 could not link against
  an 84-register device callee. LW cap 128 fell between drifting controls.
- Host loop interchange fixed tile 4096 but was not uniformly faster.
  Device cloud flags are the adopted replacement.

## Acceptance rules for any continuation

Keep logical NPROMA 32 primary, including realistic partial/non-unit blocks.
Use four-GPU synchronized makespans and immutable executables/libraries.
Pair small gains against alternating controls; record timing variability.
Investigate clock/power/thermal behavior diagnostically before attributing
drift to it; do not silently change the clock policy between variants.
GPU-only iteration is sufficient; refresh CPU at important milestones.
Keep profiling separate from production timing. Preserve frozen SP checks,
DP/SP science thresholds and the two documented SP shortwave exceptions.
Exercise >4096-column DP/SP batch-edge cases, changed resident inputs,
plain host callers, and any new ownership/concurrency behavior.
Commit validated milestones without pushing. See
`ECCKD_TRIPLECLOUDS_GPU_PORT.md` for evidence and
`SHORTWAVE_STABILITY_TODO.md` for the separate numerical investigation.
