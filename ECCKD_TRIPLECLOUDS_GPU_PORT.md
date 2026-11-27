# ecCKD + Tripleclouds accelerator port: working notes

## Full-node performance target (clarified 2026-11-27)

The target is **all four A100s versus all 128 physical EPYC cores** on a node,
not one GPU versus one CPU thread. All earlier ratios below are single-device/
single-thread development measurements and do not establish full-node parity.
Use CPU NPROMA **8 and 32**, and GPU NPROMA **32 and 1024**, as requested.
The device batch limit is 1024, so the latter case is not silently split
into 128-column solver dispatches. Resident Planck batches are also capped at
1024; default host-output callers retain 32-column staging.

### Next performance target: SP, with coupled-model constraints

**Work stopped after vector-length experiment 34355798 at the user's request.**
The adopted solver mapping remains unchanged. Prioritized continuation ideas,
measured bottlenecks and unsuccessful approaches are collected in
[`ECCKD_TRIPLECLOUDS_GPU_NEXT_STEPS.md`](ECCKD_TRIPLECLOUDS_GPU_NEXT_STEPS.md).

Latest adopted GPU configuration: logical NPROMA **32**, internal solver
bound **2048**, device cloud flags, four A100s. Fresh CPU/GPU milestone
**34350429** gives **1.707x SP** and **1.799x DP** at full-shard execution
(requested tile 8192, **4240 active** columns per GPU):

| Precision | CPU NPROMA 8 ms | CPU NPROMA 32 ms | GPU tile 1536 ms | GPU full-shard ms |
| --- | ---: | ---: | ---: | ---: |
| SP | 77.177 | 97.718 | 47.625 | 45.224 |
| DP | 106.538 | 143.020 | 63.775 | 59.217 |

GPU speedups use the faster CPU NPROMA 8 case, all 128 physical cores versus
four A100s. SP tile 1536 speedup is 1.621x. **2x is not reached**: the fresh
SP target is 38.589 ms, about 6.635 ms below the full-shard GPU result.
Scientific DP/SP validation uses the established regression configuration:
80/82 with unchanged SP exceptions, resident blocking 42/42 (34348284),
plus 8 explicit large DP/SP batch-edge runs with zero differences (34348791).
Saved SP benchmark outputs and DP/SP Meridian outputs are unchanged.
Frozen SP outputs are identical, including the milestone runs; DP benchmark
CPU/GPU gates pass. Fingerprints remain stable. These results remain specific
to this workload, compiler and batching arrangement, not a universal speedup.

The parity timings below are **DP**, not SP. SP is the primary target for
the next optimization phase; DP remains a secondary performance/numerical
check. A dedicated SP baseline from frozen source `7a21499` is recorded below.
The paired CPU SP NPROMA 8 cost is about 77 ms, so a 2x SP GPU target is
approximately 38.5 ms, not the approximately 53 ms DP target.

SP matrix **34296645**, GPU source clean at `7a21499`, NVHPC 24.5
`-O3 -Mrecursive -gpu=cc80`, CPU OpenMP 128 physical cores / four A100s,
same workload and five groups of one warm-up plus nine measurements:

| SP configuration | Median seconds |
| --- | ---: |
| CPU NPROMA 8 | 0.076931 |
| CPU NPROMA 32 | 0.097881 |
| GPU ordinary NPROMA 32 | 0.624695 |
| GPU ordinary NPROMA 1024 | 0.078111 |
| GPU logical 32, resident tile 1024 | 0.076966 |
| GPU logical 1024, resident tile 1024 | 0.080850 |

SP is essentially at parity, not the modest GPU advantage observed in DP.
All saved fields are finite; the largest reported CPU/GPU SP saved-field
difference is 0.0009460449 W m-2 (`flux_net_lw_clear`). SP CPU/GPU differences
are not judged using DP's additional benchmark limits: existing scientific
CTest thresholds/exceptions remain unchanged, and this report does not claim
the known SP instability is fixed. Freeze these GPU outputs for strict
candidate comparisons. Executable/library fingerprints are stable.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-node-34296645/results.json`.

No optimization may depend on unchanged atmospheric fields across radiation
calls. Workspace reuse must have explicit caller/context ownership, bounded
capacity/resizing, queue lifetime and concurrency semantics; no global mutable
scratch or benchmark-only input caching. Report ordinary blocking separately
from driver execution tiling; coupled callers must be able to supply the
required radiation block size/batching without hidden assumptions.

### SP lane-level LW optics (34301116 / 34301580)

SP profiling job 34298863 reproduced frozen GPU outputs exactly. Per-rank
kernel costs identified LW cloud optics (~10.6 ms), SW diagnostics (~6.9 ms)
and SW adding/sweep (~6.2 ms) as leading targets; profiling host elapsed
includes waits and must not be added to GPU durations.
Report: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-components-34298863/`.

The LW block now evaluates the original array scattering formulation per
vector lane, sharing arithmetic via `radiation_lw_ref_trans_body.h`. It
preserves the `od > 1e-3` branch and historical thin-layer formula, rather
than substituting the different scalar_omp approximation. The original CPU
array routine's preprocessed declarations/arithmetic are unchanged.
Three optics staging arrays and their separate array-call kernel are removed.
No persistent inputs or mutable global scratch are introduced.

NVHPC 24.5 DP/SP validation: GPU 80/82 with the same two accepted SP
shortwave exceptions; resident blocking 42/42 (34301116); CPU OpenMP 64/64.
Saved Meridian baseline outputs are identical to the previous beta candidate
in both precisions. Lane/array tests include adjacent representable values
around 1e-3, zero/tiny/large optical depths and conservative scattering.

Full-node SP production matrix 34301580, same flags/method as baseline:

| SP configuration | Median seconds |
| --- | ---: |
| CPU NPROMA 8 | 0.077098 |
| CPU NPROMA 32 | 0.097989 |
| GPU ordinary NPROMA 32 | 0.613427 |
| GPU ordinary NPROMA 1024 | 0.069537 |
| GPU logical 32, resident tile 1024 | 0.069186 |
| GPU logical 1024, resident tile 1024 | 0.072747 |

Best GPU time improves ~10.1% over the frozen SP baseline, giving ~1.11x
CPU/GPU speedup, still far from 2x. All candidate saved GPU fields match
the frozen SP GPU outputs exactly. DP full-node performance has not yet
been remeasured for this change.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-candidate-34301580/`.

### SP shortwave diagnostics hardware profile (34304262)

Nsight Compute, separate from performance samples, captured one full-tile
SW diagnostics kernel in the immutable SP profiling build. Its saved output
passed strict comparison with frozen SP rank-0 output. The ~1.83 ms capture
is a single-kernel diagnostic, not a full-node timing.

- Global loads/stores use ~4 of 32 bytes per sector; source analysis reports
  150,391,296 excessive sectors out of 172,193,152 (~87%).
- Memory throughput is ~604 GB/s; DRAM throughput ~39% of peak, with L2
  identified as the more heavily utilized memory resource.
- 115 registers/thread limit theoretical occupancy to 25%; achieved ~23%.
- Reported issue stalls are dominated by LG throttle (~61%) and long
  scoreboard (~37%), consistent with the strided diagnostics access pattern.

The current lane-per-level diagnostics preserve serial region/g-point sums
but access arrays whose contiguous dimension is g-point. The next experiment
should target this mismatch while retaining the exact accumulation order.
Do not follow the generic FMA/reassociation suggestion at the expense of
frozen SP agreement; do not infer a speedup from estimated profiler rules.
Any transpose/staging experiment must include its extra storage, launches,
allocation and copy costs in end-to-end timings.

Reports: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-diagnostics-ncu-34304262/`.
The earlier 34302915/34303560 attempts captured no kernels and provide no
hardware evidence. Filter-check 34303923 captured region preparation, not
SW diagnostics. Nsight Compute's demangled kernel names omit the `_gpu`
suffix shown by Nsight Systems; filter without that suffix.

### Logical NPROMA 32 execution-tile sweep (34319018)

GPU-only SP matrix, unchanged validated LW-cell binary, four A100s,
five groups of one warm-up plus nine measurements per case. CPU is not
rerun for routine experiments; frozen CPU outputs remain available for error
reporting, not a new contemporaneous speedup claim.

| Logical NPROMA | Resident execution tile | Median ms |
| --- | ---: | ---: |
| 32 | 256 | 120.971 |
| 32 | 512 | 85.336 |
| 32 | 1024 | 68.433 |
| 32 | 2048 | 74.853 |

Every saved GPU field matches the original frozen SP baseline exactly;
executable/library fingerprints remained stable. Retain 1024 as the primary
tile for logical NPROMA 32. The solver's internal 1024-column batching also
means a larger driver tile need not yield larger recurrence kernels.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-tile-sweep-34319018/`.

### Scalar spectral-bin diagnostics (34319456 / 34320177)

Split broadband and spectral diagnostics into separate kernels. Each
independent spectral bin now accumulates into scalars, replacing repeated
dynamically indexed global read/modify/write updates. Per-bin g-point order,
region grouping and direct scaling before diffuse accumulation are preserved.
No new staging arrays, persistent input cache or mutable global scratch.
The extra launch and all allocation/packing costs are included in timing.

NVHPC 24.5 DP/SP GPU regression: 80/82 with the same accepted SP exceptions;
resident blocking 42/42 (34319456). Saved Meridian outputs are identical to
the LW-cell milestone in both precisions.

GPU-only full-node SP job 34320177: logical NPROMA 32 / resident tile 1024,
five groups of one warm-up plus nine measurements. Median **64.949 ms**
versus **68.433 ms** in the unchanged-binary tile sweep (~5.1% lower elapsed).
Group medians 64.727/64.768/65.286/64.949/65.051 ms.
All saved GPU fields match the frozen SP baseline exactly; binary/library
fingerprints stable. No CPU rerun or new contemporaneous speedup claim.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-sw-sweep-34320177/`.

### Refined SP tiles and updated attribution (34320956 / 34321483)

After the scalar-bin change, repeat logical NPROMA 32 at intermediate driver
tile sizes, same five-group GPU-only method:

| Resident execution tile | Median ms |
| ---: | ---: |
| 768 | 65.306 |
| 1024 | 65.537 |
| 1280 | 62.269 |
| 1536 | 58.549 |

All saved GPU fields match frozen SP outputs exactly. Thus the coarse-sweep
1024 choice is not universal: 1536 is faster in this refined post-change
matrix. Retain both 1024 and 1536 in register-cap comparisons. This is driver
execution tiling; internal solver batches remain bounded to 1024 columns.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-sw-sweep-34320956/`.

Updated profiling 34321483, separate from production samples, reproduces
frozen SP outputs exactly. Per-rank kernel times: SW diagnostics ~3.676 ms
(previous ~6.895), LW cloud optics ~1.900 ms (previous ~10.6),
SW adding/sweep ~6.349 ms, SW output packing ~3.360 ms and LW diagnostics
~3.250 ms. The split broadband/spectral kernels use 93/80 registers per
thread; SW output packing uses 96. File-specific register caps warrant
measurement, but increased occupancy alone is not a performance result:
inspect spills/local-memory traffic and end-to-end time, preserve exact
frozen-SP agreement, and leave defaults unchanged until a gain is validated.
Report: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-sw-components-34321483/`.

### Solver loop-fusion / temporary-lifetime audit

Register experiment 34324190 is **not a valid cap comparison**: later
inline-library setup overwrote the initially installed source compile
options. Final Ninja commands contained no requested cap. Its ~58.44--58.50 ms
logical-32/tile-1536 results are controls, not evidence that register caps
are ineffective. Append caps after inline setup and verify actual compile
commands and emitted register/spill counts before accepting a rerun.

With the corrected options, a 64-register SW translation unit fails device
link: its optics kernels call the out-of-line
`radiation_two_stream_calc_ref_trans_sw_scalar_omp_`, compiled with 84
registers. An 80-register caller has the same incompatibility. Test caps
88/96/128 first; lower caps require an independently controlled callee-cap
or inlining experiment, not a global unmeasured flag change.

The SW adding and downward sweep already execute in one column/g-point
kernel, with `below`, `below_direct`, `diff`, `beam` and overlap mapping
vectors private to the recurrence. Fusion does not by itself remove every
array: the bottom-up pass produces complete `a/ad` profiles consumed in
reverse order by the top-down pass.

| Intermediate | Consumers / lifetime | Opportunity and constraint |
| --- | --- | --- |
| SW `rd` | Optics -> upward adding only | Fuse per-layer optics into adding and demote direct reflectance to a scalar; trades level parallelism for lower storage/traffic. Keep arithmetic shared with the reference path. |
| SW `r/t/td/tt` | Adding and reverse-direction sweep | Full profiles survive even if optics joins adding, unless optics is recomputed on the downward pass. Measure recomputation cost rather than assuming a saving. |
| SW `a/ad`, LW `a/s` | Opposite-direction vertical traversals | Not simple scalar-demotion candidates; retain profiles absent a different algorithm/recomputation. |
| SW `up/dn/direct`, LW `up/dn` | Recurrences -> broadband/spectral/edge diagnostics; LW also derivative normalization | Different g-point ownership and exact serial diagnostic sums prevent straightforward fusion/demotion. Cooperative staging or changed ownership needs separate validation. |
| LW `su/sd` | Cloud optics -> adding; `sd` also downward sweep | Fuse region-fraction weighting into optics immediately, removing one kernel and a second array pass; arrays themselves remain needed. Fusing optics with adding could demote `su`, but again loses level parallelism. |
| LW `tc/suc/sdc` | Clear recurrences, cloudy-region preparation and above-cloud propagation | Not dead after the clear solver. Demotion needs changes to consumer ownership, not simply adjacent-loop fusion. |
| LW `part` / normalization | Independent g-point derivative propagation -> ordered g-point sums | A reduction dependency; avoid repeated normalization or reordered sums merely to remove storage. |

Prioritize the independent LW weighting loop fusion, then benchmark the
SW optics/adding fusion with scalar `rd` as a separate candidate. Keep
register-cap build sources fixed during their A/B comparison: fusion changes
register live ranges and would otherwise confound those results. Count full
allocation, traffic, launch and spill effects in logical-NPROMA-32 GPU timings.

### Verified SW register-cap trial (34328128)

Verified register-cap trial **34328128**, same uncapped `b3531ce` physics,
logical NPROMA 32, full-node SP GPU-only controls before/after:

| SW cap | Tile 1024 ms | Tile 1536 ms |
| --- | ---: | ---: |
| Uncapped | 64.984 | 58.484 |
| 88 | 65.379 | 58.724 |
| 96 | 65.705 | 58.692 |
| 128 | 65.027 | 58.526 |
| Uncapped repeat | 65.348 | 58.594 |

No useful improvement; retain uncapped defaults. All frozen GPU saved
outputs are identical and fingerprints stable. Actual compile commands
were verified to contain each cap. PTXAS SM80 reports for cap 88/96:
adding/sweep uses 88/96 registers with 200/168 bytes spill stores and
192/160 bytes spill loads; spectral diagnostics uses 88/96 registers with
68/36 bytes spill stores and loads. These are compiler static reports,
not measured runtime traffic. Cap 128 still reports recurrence spills
(36 bytes stores/loads). Register allocation heuristics change with the
cap; do not assume a cap above a previous register count is a no-op.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-maxreg-34328128-*/`;
verified commands/compiler reports in `ecckd-tc-benchmark-5eb7eba/`.

### SW output-packing loop mapping candidate (34327801)

Isolated candidate based on `b3531ce`: explicit collapsed level/column loops
for column-contiguous broadband destinations, column/g-point loops for
surface/TOA fields, and level/column/bin loops for spectral destinations.
This replaces the gang-per-column array-section pack. No arithmetic or
diagnostic accumulation order changes; extra kernel launches are included.

GPU-only full-node SP, unchanged baseline before/after candidate:

| Logical NPROMA 32 tile | Baseline ms | Packing candidate ms | Baseline repeat ms |
| ---: | ---: | ---: | ---: |
| 1024 | 65.227 | 62.162 | 64.812 |
| 1536 | 58.478 | 55.823 | 58.518 |

All saved GPU fields match frozen SP outputs exactly and fingerprints are
stable. About 4.6% lower elapsed at tile 1536; no fresh CPU measurement.
DP/SP scientific regression validation 34329678 passed 80/82 with the same
two accepted SP exceptions, plus 42/42 resident blocking comparisons.
Saved Meridian DP/SP baseline fields are identical to the scalar-bin
milestone (34319456). Adopted after this validation; the main-tree block
header is byte-identical to the isolated validated candidate.
Source: `/perm/nams/opt/opencode-v2/ecckd-tc-sw-pack-source/`.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-pack-34327801-*/`.

The separate LW source-weighting fusion passed standard regression-flags
validation 34330301 (80/82 with unchanged SP exceptions, blocking 42/42,
Meridian saved DP/SP fields identical). Its production-flags build failed the exact-equality
resident-optics tests in both precisions (34324224/34326730), in addition
to the two known SP science exceptions. Diagnostic maxima LW/SW/SSA:
DP 4.97e-14/2.84e-14/2.22e-16; SP 2.67e-5/1.53e-5/1.79e-7; solar zero.
The failing gas-only test does not link the modified LW solver, and compares
host-prepared versus device-prepared temperatures. Investigate the build
configuration rather than accepting new failures or relaxing thresholds.
The standard regression-flags pass does not erase the additional
production-flags test result. The fusion remains unadopted.

LW fusion performance trial **34329206**, unchanged SP GPU controls bracket
the isolated candidate:

| Logical NPROMA 32 tile | Baseline ms | LW fusion ms | Baseline repeat ms |
| ---: | ---: | ---: | ---: |
| 1024 | 65.826 | 65.761 | 65.771 |
| 1536 | 58.608 | 58.440 | 58.743 |

Frozen saved GPU outputs are identical and fingerprints stable. The
sub-percent difference does not establish a robust material speedup.
Do not mix it into the independently faster packing candidate yet.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-lw-fusion-34329206-*/`.

Next isolated experiment, source
`/perm/nams/opt/opencode-v2/ecckd-tc-sw-optics-fusion-source/`: share SW layer
optics arithmetic in a sequential device helper, optionally evaluate it
within upward adding, and omit the full `rd` scratch array in production.
The original intermediate-output interface remains available when `rd`
is supplied. `rd` becomes lane-local; `r/t/td/tt` remain full profiles for
the reverse sweep. Extended independent-reference unit tests cover both
paths, delta scaling on/off, nighttime and non-unit/partial columns.
This is an unvalidated experiment, not an adopted performance result.

Initial SW fusion trial **34333627** passed its extended independent
DP/SP block unit tests and strict frozen-SP saved-output comparisons:

| Logical NPROMA 32 tile | Baseline ms | Optics/adding fusion ms | Baseline repeat ms |
| ---: | ---: | ---: | ---: |
| 1024 | 65.584 | 66.749 | 66.495 |
| 1536 | 58.589 | 58.888 | 58.726 |

No gain; do not adopt. The combined kernel's PTXAS reports exceed 200
registers/thread (both precisions), and the shared layer helper remains an
out-of-line device function. A follow-up explicitly inlines that helper
before deciding whether this is an intrinsic fusion tradeoff or avoidable
call overhead. This experiment is based on `b3531ce`, not the faster adopted
packing version. Original executable retained as
`ecckd-tc-sw-optics-fusion-build/bin/ecrad_ifs_blocked_sp-uninlined`.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-optics-fusion-34333627-*/`.

Explicit-inlining follow-up **34334979**: NVHPC confirms the layer helper
was inlined at both call sites in DP/SP. Combined-kernel register use remains
234 (DP) / 224 (SP). Tile 1024 baseline/candidate/repeat:
66.086/66.704/66.581 ms; tile 1536: 58.635/58.860/58.697 ms.
Extended unit tests pass; frozen SP saved outputs remain identical.
Still no gain: close this fusion approach without adopting it.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-optics-fusion-34334979-*/`.

### LW output-packing remap candidate (34337651)

Based on adopted SW packing `d78e13d`, change only LW output packing to
explicit collapsed level/column, column/g-point and level/column/bin loops,
matching the destination-contiguous dimensions. No arithmetic or diagnostic
summation changes; no added scratch, persistent state or input caching.

GPU-only full-node SP, unchanged adopted-SW-packing controls before/after:

| Logical NPROMA 32 tile | Baseline ms | LW packing ms | Baseline repeat ms |
| ---: | ---: | ---: | ---: |
| 1024 | 62.743 | 61.557 | 63.315 |
| 1536 | 55.857 | 54.282 | 55.697 |

Frozen SP saved fields are identical; fingerprints stable. About 2.7% lower
elapsed at tile 1536 relative to bracketed controls. No fresh CPU measurement.
DP/SP scientific validation 34337652 passed 80/82 with the same accepted
SP exceptions, plus 42/42 resident blocking checks. Saved Meridian DP/SP
fields are identical to the adopted SW-packing milestone (34329678).
Adopted after validation; main-tree LW header is byte-identical to the
isolated validated candidate.
Source: `/perm/nams/opt/opencode-v2/ecckd-tc-lw-pack-source/`.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-lw-pack-34337651-*/`.

An independent candidate based on `d78e13d` increases both internal solver
batch bounds from 1024 to 2048, keeping logical NPROMA 32 and varying driver
execution tiles. This can reduce scratch-allocation cycles for driver tiles
larger than 1024, at the cost of larger peak scratch. It introduces no
cross-call state and does not assume unchanged inputs. The experiment does
not yet include the LW packing candidate; do not combine claimed gains.
Source: `/perm/nams/opt/opencode-v2/ecckd-tc-solver-batch-source/`.

Internal-2048 trial **34338436**, based on SW packing only (`d78e13d`):

| Driver tile, logical NPROMA 32 | Internal 1024 baseline ms | Internal 2048 ms | Internal 1024 repeat ms |
| ---: | ---: | ---: | ---: |
| 1024 | — | 63.621 | — |
| 1536 | 55.696 | 49.745 | 55.732 |
| 2048 | — | 66.251 | — |
| 4096 | 111.821 | 141.393 | 115.167 |
| 8192 requested (4240 active) | — | 46.268 | — |

All saved GPU fields match frozen SP outputs exactly; fingerprints stable.
Driver tile 8192 is capped to the 4240-column shard by
`execution_blocksize`, not an actual 8192-column calculation. The 1536 case
shows a controlled improvement; there is no same-tile internal-1024
control for the full-shard case yet. Large non-monotonic costs at 2048/4096
require profiling, not extrapolation or attribution solely to allocations.
Peak scratch capacity can increase up to 2x; driver/caller ownership and
fresh-input semantics are unchanged.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-solver-batch-34338436-*/`.

Follow-up combines internal 2048 with adopted LW packing (`bf3126c`),
includes same-tile full-shard controls, and profiles driver tiles
1536/4096/8192 separately. Scientific DP/SP validation also needs explicit
2048-boundary/tail cases: the ordinary Meridian fixture has only 32 columns.
`test/ifs/check_gpu_solver_batches.py` compares immutable same-precision GPU
builds on a >4096-column input, including full-shard, exact-2048 and
2080-column execution tiles, repeated calls and strict saved-output checks.
Do not treat the small-domain 42-case blocking suite alone as coverage of
the new internal boundary.

Combined LW packing + internal-2048 trial **34341603**:

| Driver tile, logical NPROMA 32 | Internal 1024 baseline ms | Combined internal 2048 ms | Internal 1024 repeat ms |
| ---: | ---: | ---: | ---: |
| 1536 | 54.218 | 49.306 | 54.221 |
| 2048 | — | 63.319 | — |
| 3072 | — | 52.194 | — |
| 4096 | — | 142.686 | — |
| 8192 requested (4240 active) | 48.105 | 45.075 | 45.515 |

All saved SP fields are identical; fingerprints stable. Tile 1536 establishes
~9.1% lower elapsed in this bracketed comparison. Full-shard control drift
precludes claiming the entire early-control/candidate difference as a batch
speedup; an alternating ten-pair GPU-only repeat is required. Scientific
standard-flags validation 34341622 passes 80/82 with unchanged SP exceptions
and blocking 42/42; the explicit large DP/SP batch-edge gate subsequently
passes in 34343360 (below).
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-combined-batch-34341603-*/`.

Attribution **34341613** (older SW-packing/internal-2048 diagnostic build,
not a production sample) reproduces frozen SP outputs exactly at all tiles.
Tile 4096 spends per-rank host-inclusive 45.341 ms LW and 53.256 ms SW in
`allocate_stage`; tile 8192/active4240 spends 1.603/1.142 ms, and tile 1536
2.340/1.807 ms. Representative rank-0 CUDA APIs inside these staging ranges
total only about 0.5 ms at tile 4096. The dominant excess is outside those
traced CUDA calls, not an observed increase in device kernel duration.
Do not label the entire range as CUDA allocation time or CPU busy time.
Reports: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-batch-components-34341613-*/`.

Follow-up attribution separates host cloud-mask construction from the rest
of staging. An isolated candidate replaces the host logical transpose with
explicit level/column loops, reading column-contiguous cloud fraction;
LW topmost-cloud classification is fused into the same pass. The transpose
is a suspect, not yet a proven cause of the slow power-of-two tiles.
Source: `/perm/nams/opt/opencode-v2/ecckd-tc-clear-layout-source/`.

Ten-pair alternating full-shard repeat **34343108**, one process group of
one warm-up plus nine measured iterations per variant/pair:
baseline/candidate medians **47.529/45.907 ms**; median paired
candidate/baseline ratio **0.95490**. Candidate is faster in 7/10 pairs;
substantial variability remains (paired ratios 0.863--1.056). This supports
a modest benefit here, not the full difference from the earlier 48.105 ms
control or a universal speedup. Every strict frozen-output check passes.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-full-shard-paired-34343108/`.

Explicit large-batch validation **34343360** completes 8 DP/SP GPU runs
against immutable same-precision internal-1024 builds, zero differences.
Input has 4240 columns; tiles 2048/2080/full-shard exercise exact and partial
tails and non-unit internal starts 2049/4097. Fingerprints are stable.
Together with 34341622 (80/82, unchanged exceptions; blocking 42/42;
Meridian saved fields identical), this validates adoption of internal 2048.
Main solver headers are byte-identical to the validated combined candidate.
Solver scratch may grow up to 2x; input freshness and per-call ownership
are unchanged. No new contemporaneous CPU measurement is claimed.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-solver-batch-edges-34343360/`.

Refined host-cloud-flag attribution **34344213** reproduces frozen SP
outputs exactly. At tile 4096, per-rank LW/SW host-cloud-flag times are
45.180/50.319 ms; remaining exclusive staging is just 0.597/0.563 ms.
At full-shard execution the flag phases are 0.990/0.608 ms. The excess
is therefore in host mask/top construction, not the remaining staging.
This still does not identify which compiler/CPU memory mechanism causes it;
the explicit-loop layout candidate remains a separate experiment.
Reports: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-batch-components-34344213-*/`.

Host explicit-loop experiment **34344577**, same internal-2048/LW-packing
physics, all saved SP fields identical and fingerprints stable:

| Logical NPROMA 32 driver tile | Baseline ms | Host-loop candidate ms | Baseline repeat ms |
| ---: | ---: | ---: | ---: |
| 1536 | 48.139 | 47.408 | 48.707 |
| 2048 | — | 52.091 | — |
| 4096 | 142.423 | 47.792 | 140.420 |
| 8192 requested (4240 active) | 42.493 | 47.312 | 46.205 |

This removes the extreme tile-4096 penalty but is not uniformly faster;
do not adopt as-is. It implicates host traversal/layout, without proving a
particular cache/compiler mechanism. Full-shard baseline variability remains.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-clear-layout-34344577-*/`.

A separate device-cloud-flags candidate uses the fraction already mapped
by both solver wrappers for region/overlap calculations. It adds a shared
`radiation_regions` mask/top kernel, preserves `fraction <= 0` (not the PDF
threshold), clear sentinel interfaces and all-clear top=nlev+1, and keeps
queue-1 ordering explicit. Plain host callers get a per-call fraction mapping;
there is no cross-call cache or global mutable workspace.
Extended DP/SP region tests cover non-unit columns, changing fresh mappings,
all-clear/mixed/tiny-positive fractions, both optional-top forms and stale host
fraction copies. Initial performance and regression results are recorded below.
Source: `/perm/nams/opt/opencode-v2/ecckd-tc-device-cloud-flags-source/`.

Device-flag trial **34348485**, before/after controls from adopted internal
2048 code, same full-node SP method:

| Logical NPROMA 32 driver tile | Baseline ms | Device flags ms | Baseline repeat ms |
| ---: | ---: | ---: | ---: |
| 1536 | 49.509 | 47.879 | 50.860 |
| 4096 | 138.769 | 46.233 | 139.170 |
| 8192 requested (4240 active) | 46.648 | 44.852 | 46.076 |

Frozen SP fields are identical; fingerprints stable. Standard DP/SP
validation **34348284**: 80/82 with unchanged SP exceptions, blocking 42/42;
saved Meridian DP/SP fields identical to internal-2048 baseline. Large
DP/SP boundary validation **34348791**: 8 runs, zero differences, stable
fingerprints. Region tests cover both optional-top forms and stale host
fractions. An additional same-mapping device-input-update assertion
subsequently passes at the milestone below, with fresh CPU/SP/DP GPU timings.
Do not infer a new CPU/GPU ratio from these GPU-only A/B results.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-device-cloud-flags-34348485-*/`,
`ecckd-tc-layout-validation-34348284/`, `ecckd-tc-solver-batch-edges-34348791/`.

Fresh full-node milestone **34350429**, NVHPC 24.5, same Release performance
flags, five groups of one warm-up plus nine measured iterations per case:
the table at the top records both CPU blocking choices and logical-NPROMA-32
GPU tiles, SP first and DP as a secondary check. All SP GPU saved fields
match frozen source `7a21499` exactly; inherent SP CPU/GPU maximum remains
0.0009460449 W m-2 in clear-net LW. DP maximum CPU/GPU difference is
3.72187e-7 W m-2 in clear direct surface SW, passing unchanged benchmark
gates. Executables and loaded-library hashes are stable.
The extra DP/SP region assertions updating device fraction while retaining
the same mapping and a stale host copy both pass. Model state is recomputed
from current mapped fields on each call, not cached input values.
Main source matches the isolated validated candidate; device flags are adopted.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-device-flags-milestone-34350429-sp/`
and `ecckd-tc-device-flags-milestone-34350429-dp/`.

### Post-milestone LW diagnostics and register experiments

Isolated LW scalar-bin split **34353640**, based on `8900d4a`, preserves
every frozen SP field but does not improve production timing:

| Logical NPROMA 32 driver tile | Baseline ms | LW scalar bins ms | Baseline repeat ms |
| ---: | ---: | ---: | ---: |
| 1536 | 47.558 | 48.169 | 47.721 |
| 8192 requested (4240 active) | 45.004 | 45.486 | 43.959 |

Do not adopt. The successful SW split is not a general proof that splitting
all diagnostics helps; additional passes/launches must pay for themselves.
Source: `/perm/nams/opt/opencode-v2/ecckd-tc-lw-diagnostics-source/`;
results: `ecckd-tc-sp-lw-followup-34353640-*/`.

Verified LW-only cap-128 trial **34353642**, same uncapped baseline:

| Logical NPROMA 32 driver tile | Baseline ms | LW cap 128 ms | Baseline repeat ms |
| ---: | ---: | ---: | ---: |
| 1536 | 45.886 | 45.429 | 44.986 |
| 8192 requested (4240 active) | 43.472 | 42.323 | 41.574 |

All saved outputs are identical and fingerprints stable, but the candidate
lies between drifting controls at both tiles. No convincing gain is
established; retain uncapped defaults. Final compiler command contains the
cap; SM80 clear solver uses 128 registers with 16 bytes each of spill stores
and loads (static compiler counts, not measured runtime traffic).
Do not promote the fastest individual control to a new CPU/GPU milestone.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-lw-followup-34353642-*/`.

Next isolated experiment changes only SW recurrence lane mapping:
explicit gang/vector with vector lengths 64/128/256. Include explicit 128
to distinguish the directive change from length tuning; preserve the
sequential vertical traversal and arithmetic order. Each built executable
is frozen separately before the GPU-only matrix starts.
Source: `/perm/nams/opt/opencode-v2/ecckd-tc-sw-vector-source/`.

Final vector trial **34355798**, preprocessed 64/128/256 directives verified,
executables frozen separately; all saved SP fields identical and fingerprints
stable:

| SW recurrence mapping | Logical 32 / tile 1536 ms | Logical 32 / full-shard ms |
| --- | ---: | ---: |
| Adopted baseline | 45.338 | 45.305 |
| Explicit 64 | 45.258 | 43.580 |
| Explicit 128 | 47.522 | 43.863 |
| Explicit 256 | 46.840 | 45.214 |
| Adopted baseline repeat | 48.630 | 45.049 |

64 is promising for paired follow-up, not adopted: explicit 128 is close in
the full-shard case, tile-1536 controls drift, and DP/SP acceptance validation
was not run for these experimental variants. PTXAS recurrence register counts
64/128/256 lanes: 126/106/106, no reported spills. Thus fewer lanes did not
simply reduce register use. No new CPU/GPU speedup claim; the confirmed
milestone remains 34350429. No further experiments are launched.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-sp-sw-vector-34355798-*/`.

### Current confirmed DP result: full-node parity reached

Clean source **`061bb53`**, NVHPC 24.5, 128 physical EPYC cores versus four
A100-SXM4-40GB GPUs, same 16,960 columns. Both benchmark binaries were rebuilt
from this revision: Release `-O3 -Mrecursive`, CPU OpenMP ON (128 threads),
GPU OpenACC `-gpu=cc80` with host OpenMP OFF. Timing is double precision;
numerical validation covers both precisions.
Two separate allocations on **ac6-301.bullx** reproduce
the result; this is not a cross-node or multi-workload generalization.
Each case uses five process groups, one warm-up and nine measurements per
group. Shared monotonic timing reports four-rank node makespan, not average
rank time. NVTX is OFF in these performance builds.

| Configuration | 34241134 median s | 34245180 median s |
| --- | ---: | ---: |
| CPU NPROMA 8 | 0.105988 | 0.105879 |
| CPU NPROMA 32 | 0.142313 | 0.142778 |
| GPU ordinary NPROMA 32 | 0.713593 | 0.716279 |
| GPU ordinary NPROMA 1024 | 0.101374 | 0.101388 |
| GPU logical 32, resident tile 1024 | 0.099342 | 0.099544 |
| GPU logical 1024, resident tile 1024 | 0.104929 | 0.105304 |

Best GPU elapsed time is **6.0–6.3% lower** than best CPU time (about
**1.06–1.07 times throughput**). Ordinary GPU NPROMA 1024 is also faster than
CPU NPROMA 8; ordinary GPU NPROMA 32 is still slow and requires execution
tiling to reach parity. This is a modest workload-specific advantage, not a
general claim that every GPU configuration is faster.

Both manifests record clean source and identical executable/shared-library
fingerprints before, after and across the two allocations. Maximum GPU start
skew is 0.160 ms. All reconstructed saved outputs are finite; maximum saved
CPU/GPU error remains **3.72187e-7 W m-2**. Temperature preparation changes
the 16 first-group GPU shard outputs by at most 2.27374e-13 W m-2 relative
to the preceding milestone; saved Meridian DP/SP baselines remain identical.

Results and full logs:
`/perm/nams/opt/opencode-v2/ecckd-tc-node-34241134/` and
`/perm/nams/opt/opencode-v2/ecckd-tc-node-34245180/`.
The full-node GPU time improved from the original valid 0.954463 s baseline
to approximately 0.0994 s (about 9.6 times faster).

Validation of the tested implementation:

- CPU OpenMP, four threads, DP/SP selected regression: **64/64**.
- A100 DP/SP selected regression: **80/82**, only the two unchanged accepted
  SP comparisons at 0.0020752 versus 0.002 W m-2 (34239959).
- Resident DP/SP partial/odd/oversized/repeated blocking matrix: **42/42**.
- Integrated non-unit-start Planck/absorption tests include stale host
  pressure/temperature/mixing ratios/albedo and partial 32/1024 batches.
- General-cloud DP/SP tests cover eight mode combinations, strided/non-unit
  columns and zero-extent LW scattering outputs.
- Benchmark/replay helper tests: 11/11; NVTX attribution helper tests: 3/3.
- The broader GPU suite was not declared clean: earlier SPARTACUS/cloudless
  failures outside the selected suite remain documented and uninvestigated.
- Shared-object GPU concurrency from host threads remains unvalidated.
  Current measurements use four independent processes, one GPU each; the
  agreed future four-Slurm-task launcher migration is deferred.

### Final separate component attribution (34241254)

Same source, separate `ENABLE_NVTX=ON` build, four ranks, one warm-up plus
three attribution iterations, 4,240 columns per rank. These are **not**
production samples; existing coarse profiling waits can perturb overlap.

| Component | Host inclusive ms/rank/iteration | Attributed GPU kernels ms |
| --- | ---: | ---: |
| ecCKD gas optics | 6.413 | 5.681 |
| General cloud optics | 1.110 | 0.487 |
| Aerosol optics | 2.877 | 1.958 |
| LW Tripleclouds | 34.113 | 26.178 |
| SW Tripleclouds | 30.337 | 23.333 |

Host elapsed includes waits, not just CPU busy work. GPU kernel durations
are separately attributed through CUDA API correlation; do not add them to
host times or sum inclusive nested ranges. LW's historical `download` range
is now a 23.27 ms wait with zero GPU copy time. Remaining costs include
LW cloud-layer optics (12.56 ms GPU kernels), SW diagnostics (8.35 ms GPU),
driver model upload (13.25 ms host / 8.15 ms GPU copies), and 19.97 ms
exclusive host elapsed in the driver radiation-tile range.
Full JSON/Markdown, per-rank Nsight reports, SQLite exports and summaries:
`/perm/nams/opt/opencode-v2/ecckd-tc-components-34241254/`.

### Original/current CPU A/B audit (34293056 / 34294965)

Compare pre-port physics `5586411` against `7a21499`, same NVHPC 24.5
Release/OpenMP flags, 128 physical cores, identical driver instrumentation,
and alternating process order within five paired groups per precision/block.
No scientific source was transplanted into the baseline worktree.

| Case | Baseline median ms | Current median ms | Median paired current/baseline |
| --- | ---: | ---: | ---: |
| DP NPROMA 8 | 106.058 | 108.186 | 1.0207 |
| DP NPROMA 32 | 143.185 | 143.053 | 1.0005 |
| SP NPROMA 8 | 77.029 | 76.956 | 0.9984 |
| SP NPROMA 32 | 97.615 | 97.896 | 1.0019 |

The initial DP8 ~2.1% slowdown warranted a targeted ten-pair repeat on the
same ac6-300 node, with unchanged binaries/libraries: baseline/current medians
106.190/106.360 ms, paired ratio 1.00162. Thus the 2.1% effect did not
reproduce in the longer repeat. SP differences are around 0.2% in this test;
do not extrapolate a universal no-regression proof to other workloads.
All saved outputs in both jobs are identical; all library fingerprints stable.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-cpu-ab-34293056/` and
`ecckd-tc-cpu-ab-34294965/`.

### Device-allocation audit and fixed beta overlap (34294074 / 34295816)

Separate NVHPC retained-PTX build:
`/perm/nams/opt/opencode-v2/ecckd-tc-allocation-audit/`.
`test/audit_cuda_ptx_allocations.py` distinguishes device-heap calls, fixed
local storage and unresolved calls; host CUDA allocation traces alone cannot
detect device `malloc`. The generic beta-overlap automatic array
`op_x_frac_min(nreg)` emits `malloc(24)` inside the Tripleclouds DP overlap
kernel even for nreg=3. This branch is inactive in the alpha-overlap baseline,
but matters for supported coupled beta-overlap configurations.

A fixed-three-region wrapper now shares the original arithmetic through
`radiation_beta_overlap_body.h`. The generic CPU function's preprocessed
declarations/executable lines are unchanged. No input caching, model ownership
change or module-global mutable workspace is introduced.
The Tripleclouds overlap entry point changes from reachable malloc/free and
1040 bytes of PTX local depot to no reachable heap calls and zero local depot.
The generic device beta function and legacy ICA derivative routine still
contain heap allocation; they are not the current block-solver path.
Retained PTX found no malloc in the current LW/SW block units; array slices
and external-call/stack behavior still need ongoing inspection, not a blanket
claim that every coupled code path is allocation-free.

Audit reports: `allocation-audit-before.json` and
`allocation-audit-fixed-beta.json` in `ecckd-tc-benchmark-5eb7eba/`.
Candidate PTX/build: `/perm/nams/opt/opencode-v2/ecckd-tc-gpu-next/`.
A100 selected DP/SP regression: 80/82 with unchanged SP exceptions; blocking
42/42 (34294074). Extended overlap tests cover random/maximum beta overlap,
including the zero-denominator branch, and non-unit columns.

One-GPU **DP diagnostic**, same 4240-column shard, one warm-up/five measured
iterations per binary/mode (34295816): alpha 108.138 -> 105.727 ms;
beta 643.560 -> 105.419 ms, zero saved within-GPU differences.
The beta improvement is about 6.1x for this diagnostic, not an SP or full-node
speedup claim. Results: `ecckd-tc-beta-allocation-ab-34295816/results.json`.

### First valid full-node matrix

Job **34197959**, source `58af9d1`, uses synchronized per-iteration monotonic
bounds, topology-local host cores `[32,0,96,64]`, and fixed executable hashes.
Source status was clean. Each case has five process groups and nine measured
iterations after one warm-up: 45 samples per case.

| Resources / logical NPROMA / execution mode | Median seconds |
| --- | ---: |
| 128 CPU cores / 8 | 0.107761 |
| 128 CPU cores / 32 | 0.144162 |
| Four GPUs / 32 / ordinary | 1.310495 |
| Four GPUs / 1024 / ordinary | 0.959443 |
| Four GPUs / 32 / resident 1024-column tiles | 0.954463 |
| Four GPUs / 1024 / resident 1024-column tiles | 0.962185 |

At this initial milestone the best GPU case was **8.86 times slower than the
best CPU case**; parity had not yet been reached. All reconstructed saved numeric outputs
were finite, with maximum CPU/GPU saved-field difference 3.72e-7 W m-2;
CPU outputs were identical across both block sizes. Maximum GPU rank start
skew was 0.241 ms. See
`/perm/nams/opt/opencode-v2/ecckd-tc-node-34197959/results.json`.

That directory also contains complete rank-0 Nsight captures and CSV/SQLite
exports for ordinary NPROMA=1024 and logical NPROMA=32/resident tile=1024.
These profiling runs are separate from timing samples. The resident capture
still shows expensive host handoffs: interface SW optics download, ecCKD
optical-depth downloads/reuploads, region/overlap downloads and solver-output
downloads. GPU kernel time totals roughly 0.8 s over ten rank-0 iterations;
GPU copies roughly 2.5 s, with additional host preparation/runtime overhead.
Event durations overlap and are not additive exclusive wall-time attribution.

The next staging reduction removes bulk optics downloads at the OpenACC
Tripleclouds solver boundary and retains region/overlap scratch through the
block solve. Only cloud masks/solar angles and the host flux bridge remain;
the LW aerosol-scattering and OpenMP-target fallbacks retain full staging.
A100 regression passed 76/78 (34201906), with the two unchanged SP SW failures.
Full-node timing for this change is recorded below.

A separate CPU-stack sampling capture of the frozen matrix executable is
`nsys-host-sampling-valid.nsys-rep`/`.sqlite` in the matrix directory (34201826).
The copied executable needs `LD_LIBRARY_PATH` pointing to the original
`ecckd-tc-bench-node-gpu/lib` for its unchanged dummy profiling library.
Leaf samples are dominated by host memory copies (3,636 samples in
`__c_mcopy8_nt_avx2`) and SW/LW block solver host output packing
(1,424/679 leaf samples). These sample counts are not exclusive wall times;
they identify GPU-to-host diagnostic downloads and strided host packing as
additional important targets. Nested NVTX component attribution is recorded below.

### Bridge removal and nested attribution (jobs 34206367 / 34206904)

The unchanged full-node methodology gives these median node times after
bridge removal (NVTX disabled):

| Configuration | Seconds |
| --- | ---: |
| CPU NPROMA 8 | 0.107553 |
| CPU NPROMA 32 | 0.142862 |
| GPU NPROMA 32 | 1.151012 |
| GPU NPROMA 1024 | 0.778408 |
| GPU NPROMA 32, resident tile 1024 | 0.775469 |
| GPU NPROMA 1024, resident tile 1024 | 0.790679 |

Results: `/perm/nams/opt/opencode-v2/ecckd-tc-node-34206367/results.json`.
Best GPU improves 18.8% from 0.954463 s, but remains 7.21 times slower than
CPU NPROMA 8. All reconstructed outputs are finite; maximum saved CPU/GPU
difference remains 3.72187e-7 W m-2. The benchmark candidate includes the
component macros compiled out; no NVTX calls or new synchronization.

Separate four-rank profiling build: `ecckd-tc-profile-components`, NVHPC 24.5,
`ENABLE_NVTX=ON`; exports and reproducible component reports:
`/perm/nams/opt/opencode-v2/ecckd-tc-components-34206904/`.
One warm-up and three measured attribution iterations per rank, 4,240 columns
per rank. These are NOT production performance samples: coarse existing NVTX
ranges synchronize. Host inclusive means: SW solver 243 ms, gas optics
214 ms, LW solver 198 ms, cloud optics 49 ms, aerosol optics 3 ms.
Exclusive host output packing is 102.5 ms SW plus 52.7 ms LW; flux input/output
bridges total about 115 ms. Host elapsed values include waits. GPU kernel/copy
durations are assigned separately using CUDA API correlations; inclusive
parents must not be summed, nor GPU durations added to host elapsed times.
The iteration barrier is separately tagged and excluded from benchmark timing.
SW adding/sweeping are fused and cannot be honestly split by host ranges.
The three attribution helper unit tests pass, alongside six harness tests.

Next target: pack diagnostics directly into mapped device flux fields, retaining
the default host-output calling convention for callers without device residency.
Direct DP/SP baseline comparison and the resident blocking matrix must be rerun
for that change; the bridge-removal integrated regression remains 76/78 with
the same two accepted SP failures (job 34201906).

After this packing milestone, focus on SW Tripleclouds as a component-level
parity demonstrator, rather than spreading kernel work across the scheme.
Measure the full-node CPU SW contribution at NPROMA 8/32 and four-GPU SW
cost at logical NPROMA 32/1024, retaining the same input and diagnostics.
Compare complete component paths, including preparation, allocation, packing
and transfers, not just GPU kernels. The initial attributed SW kernel work is
about 21 ms per rank/iteration versus 243 ms inclusive host elapsed time.
This gap motivates removing the remaining host detours first; it is not proof
of component parity. Establish a CPU component budget and optimize SW until
its complete cost is comparable, then use the remaining component shares to
assess whether similar improvements could realistically give overall parity.

### Device diagnostic packing (jobs 34209651 / 34209862 / 34210159)

The OpenACC interface now explicitly opts into device flux outputs in the
block-wide LW (without aerosol scattering) and SW solvers. Packing occurs on
device before scratch release; final diagnostics no longer download for host
transposition and subsequent upload. Existing direct callers default to host
outputs; CPU/OpenMP-target and LW aerosol-scattering behavior is retained.
The optional `do_device_flux` argument requires the flux object and associated
fields to be mapped, and leaves their host copies stale until explicitly updated.

NVHPC 24.5 / A100 validation:

- The established 78-test GPU selection passes 76/78, retaining only the two
  accepted SP SW failures at 0.0020752 W m-2 (34209651).
- An accidentally unfiltered broader CTest run passes 204/228; its additional
  failures are SPARTACUS execution failures and cloudless comparisons outside
  this selection. They have not been investigated or claimed fixed.
- Resident blocking DP/SP matrix passes all 42 cases (34210159).
- DP and SP saved baseline outputs are identical to those from the earlier
  resident validation job 34197024. All 16 first-group full-node GPU shard
  outputs are identical to bridge-removal job 34206367.
- CPU benchmark target rebuilds successfully.

Full-node medians, same methodology and unchanged saved-error gates:

| Configuration | Seconds |
| --- | ---: |
| CPU NPROMA 8 | 0.107846 |
| CPU NPROMA 32 | 0.143763 |
| GPU NPROMA 32 | 0.906789 |
| GPU NPROMA 1024 | 0.480217 |
| GPU NPROMA 32, resident tile 1024 | 0.471449 |
| GPU NPROMA 1024, resident tile 1024 | 0.475201 |

Results: `/perm/nams/opt/opencode-v2/ecckd-tc-node-34209862/results.json`.
Best GPU improves 39.2% versus bridge removal, and 50.6% versus the original
valid full-node baseline, but remains 4.37 times slower than CPU NPROMA 8.
Maximum saved CPU/GPU difference remains 3.72187e-7 W m-2. A refreshed
NVTX profile is recorded below; focus next on complete SW component parity.

Refreshed separate NVTX capture (34211603) is in
`/perm/nams/opt/opencode-v2/ecckd-tc-components-34211603/`.
SW inclusive elapsed time is now 45.25 ms per rank/iteration (previously
243.09 ms); output packing is 7.02 ms host elapsed / 4.20 ms GPU kernel time.
LW is 64.63 ms, while gas-optics host elapsed is 334.36 ms in this capture.
Profiled end-to-end timing and transfer waits vary and remain distinct from
production samples. The complete SW path is now well below the total CPU
scheme time, but its CPU component budget has not yet been established.

A separate compile-time-gated SW replay experiment is being prepared to
compare CPU/GPU warmed incremental complete solver-boundary costs. It repeats
only the SW boundary with fixed real optics, fits synchronized full-node time
versus replay count, and reports adjacent slopes and residuals rather than
mistaking kernel duration for full component cost. Replay builds and timings
are explicitly separate from the production benchmark builds/results.

Initial replay experiment 34213423:
`/perm/nams/opt/opencode-v2/ecckd-tc-sw-replay-34213423/sw-component-costs.json`.
The CPU NPROMA 8 slope is 46.96 ms (adjacent slopes 45.23/48.70 ms),
and CPU NPROMA 32 is 58.62 ms (59.34/57.90 ms). Saved outputs pass the
same within/cross-count comparison gates.
GPU NPROMA 32 gives 192.66 ms incremental cost, but the 1024-column ordinary
and logical-32 resident fits are nonmonotonic and must be rejected. Logical
1024 resident gives 29.47 ms with adjacent slopes 24.51/34.43 ms, not stable
enough for a parity claim. In particular, added SW solves sometimes reduce
whole-scheme time, so upstream/allocation variation overwhelms subtraction.
Do not present the negative slope or 27.64 ms logical-32 fitted slope as
component performance.

The follow-up dedicated GPU replay instrumentation times each complete SW
boundary directly, drains preceding LW work outside it, and records first
versus additional solves. The report sums tile intervals per rank and takes
the maximum rank work per iteration; this is explicitly not synchronized
standalone SW makespan. Production builds remain unchanged. An automatic
linearity screen flags nonpositive/inconsistent adjacent replay slopes.

For current testing retain the single Slurm launcher with four bound GPU
worker processes; a future switch to four Slurm tasks with one GPU each is
deferred, as agreed with the user.

### Direct SW boundary timing (34219886)

Results:
`/perm/nams/opt/opencode-v2/ecckd-tc-sw-replay-34219886/sw-component-costs.json`.
NVTX is OFF. Same four-GPU/128-core allocation, six-case blocking matrix,
five process groups and nine post-warm-up iterations; all saved output gates
within and across replay counts passed.

| Configuration | First SW solve, replay count 1 (ms) | Additional SW solves, replay count 5 (ms) |
| --- | ---: | ---: |
| GPU ordinary NPROMA 32 | 187.57 | 186.89 |
| GPU ordinary NPROMA 1024 | 33.59 | 30.45 |
| GPU logical 32, resident tile 1024 | 33.32 | 30.72 |
| GPU logical 1024, resident tile 1024 | 32.69 | 31.25 |

These values are medians of maximum per-rank SW work per iteration, summed
over that rank's execution tiles. The first solve excludes preceding LW work;
additional solves reuse optics and input caches. CPU warmed incremental
full-node estimates reproduce at 46.81 ms NPROMA 8 and 58.56 ms NPROMA 32,
with adjacent slopes 45.25/48.37 and 59.13/58.00 ms respectively.
The 1024-column GPU results are below that CPU SW budget, an encouraging
component-level feasibility result. They are not identical timing metrics,
so do not claim certified synchronized standalone component parity.
Ordinary GPU NPROMA 32 remains much slower: retain execution tiling.

The earlier like-for-like NVTX captures show full SW inclusive host elapsed
time reduced from 243.09 to 45.25 ms (5.37 times), while these new unsynchronized
per-rank work timers give about 33 ms. Do not mix those measurements to invent
a larger speedup. Whole-scheme production GPU time remains 0.471449 s versus
CPU 0.107846 s; component feasibility is not overall parity.

Next decisions should use this SW result to assess the larger remaining
ecCKD preparation/staging cost. Also investigate why replay-induced
allocation/host-staging changes make some whole-scheme GPU subtraction fits
nonmonotonic; the direct SW costs are stable despite that variation.

### Resident ecCKD optical outputs (34224983 / 34225043)

The radiation interface opts into device-resident ecCKD optical depths,
SW single-scattering albedo and incoming SW radiation. This removes the
GPU-to-host-to-GPU bridge after absorption/Rayleigh combination. Direct
`gas_optics` callers retain host outputs by default; Planck outputs still
use the existing host convention and are uploaded separately. OpenMP-target
and CPU behavior is unchanged.

NVHPC 24.5 / A100 regression passes 76/78 with the same accepted SP SW
failures, and the resident DP/SP blocking matrix passes 42/42 (34225043).
Saved DP/SP blocking baselines and all 16 first-group full-node GPU shard
outputs are identical to the preceding packing milestone. Maximum saved
CPU/GPU difference remains 3.72187e-7 W m-2.

Full-node medians, unchanged methodology:

| Configuration | Seconds |
| --- | ---: |
| CPU NPROMA 8 | 0.107937 |
| CPU NPROMA 32 | 0.144115 |
| GPU NPROMA 32 | 0.830712 |
| GPU NPROMA 1024 | 0.258539 |
| GPU NPROMA 32, resident tile 1024 | 0.256126 |
| GPU NPROMA 1024, resident tile 1024 | 0.260827 |

Results: `/perm/nams/opt/opencode-v2/ecckd-tc-node-34224983/results.json`.
Best GPU improves 45.7% from 0.471449 s, and is now 2.37 times slower than
CPU NPROMA 8. No full-node parity claim. The next staging target is Planck
input/output packing. Integrated DP/SP non-unit-start Planck tests pass on
A100 (34227070), with zero saved Planck difference from the CPU table
calculation. They exercise columns 7:1035 of 1041, partial 32/1024-column
batches, nonuniform temperatures/albedo, and verify both default host and
opt-in resident optical-output conventions.

### Resident Planck packing/scattering (34227961 / 34228139 / 34228727)

An independent `do_resident_planck` opt-in keeps mapped Planck outputs on
device, packs temperature/emissivity inputs there, and scatters interpolation
results directly to `planck_hl`/`lw_emission`. Device batches are capped at 1024
columns; default host-output callers retain 32-column staging. The radiation
interface opts in and no longer downloads skin temperature/albedo or uploads
the finished Planck outputs. CPU and OpenMP-target behavior is unchanged.

- A100 selected regression passes 78/80, with only the same two accepted SP
  failures at 0.0020752 W m-2 (34227961).
- Both integrated non-unit-start Planck tests pass, including columns 7:1035,
  partial 32/1024-column batches, and stale-host/device-output semantics.
- Resident blocking passes 42/42; saved DP/SP baselines are identical.
- All 16 first-group full-node GPU shard outputs are identical to the prior
  ecCKD residency milestone. Maximum saved CPU/GPU error remains 3.72187e-7.
- CPU benchmark target rebuilds; its executable/library were finished before
  the full-node allocation started (12:32:56 / 12:33:49 UTC).

Full-node medians:

| Configuration | Seconds |
| --- | ---: |
| CPU NPROMA 8 | 0.106901 |
| CPU NPROMA 32 | 0.143049 |
| GPU NPROMA 32 | 0.773756 |
| GPU NPROMA 1024 | 0.169333 |
| GPU NPROMA 32, resident tile 1024 | 0.167664 |
| GPU NPROMA 1024, resident tile 1024 | 0.175001 |

Results: `/perm/nams/opt/opencode-v2/ecckd-tc-node-34228139/results.json`.
Best GPU improves 34.5% from 0.256126 s, but remains 1.57 times slower than
CPU NPROMA 8. No overall parity claim.

Separate NVTX capture 34228727:
`/perm/nams/opt/opencode-v2/ecckd-tc-components-34228727/`.
Mean per-rank inclusive host elapsed costs: gas optics 18.25 ms (Planck
6.55 ms), cloud optics 50.73 ms, LW 56.79 ms and SW 32.95 ms. LW's historical
`download` range is now mostly a wait for preceding GPU work, not a download.
GPU LW adding costs 17.42 ms and cloud-layer optics 12.03 ms. Host range times
include waits; GPU operation durations remain separate, non-additive columns.
Next inspect LW adding's gang/vector mapping and general-cloud host staging.

### LW adding lane mapping (34230025 / 34230208)

Explicit gang/vector mapping now assigns one column/g-point recurrence per
lane, with sequential inner loops and unchanged arithmetic/summation order.
Nsight's rank-0 resident capture changes full-batch launch geometry from
32768 gangs x 128 threads to 256 gangs x 128 threads. Across ten iterations,
adding kernel time falls from 193.105 to 22.822 ms (8.46 times faster).
These captures are separate from production timing samples.

Full-node medians: CPU NPROMA 8/32 = 0.107533 / 0.142874 s; GPU ordinary
NPROMA 32/1024 = 0.773821 / 0.157305 s; GPU logical 32/1024 with resident
1024-column tiles = 0.156475 / 0.163493 s. Best GPU improves 6.7% from
0.167664 s, and remains 1.46 times slower than CPU NPROMA 8.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-node-34230208/results.json`.

A100 validation: 78/80 selected tests with the unchanged two SP exceptions,
42/42 resident blocking cases, identical saved DP/SP blocking baselines and
all 16 first-group full-node GPU shard outputs. Maximum saved CPU/GPU error
remains 3.72187e-7 W m-2. Next target: general-cloud water-path preparation,
normalization and their redundant host transfers.

General-cloud device residency is under validation. The optional
`do_device_outputs` path initializes optics, prepares in-cloud water paths,
and applies extensive delta scaling/normalization on device, while retaining
the existing per-type optical-property kernels and default host-output path.
All type kernels and scratch reuse stay ordered on OpenACC queue 1.

The first regression (34232637) exposed missing PRESENT mappings for
zero-extent LW scattering outputs in absorption-only configurations; the
device-side conditional was insufficient. Separate host-guarded scattering
initialization fixes this. Corrected regression (34233683) passes 80/82 with
the unchanged two accepted SP exceptions, and all 42 resident blocking cases.
Saved DP/SP baselines are identical to the preceding LW mapping milestone.
The expanded selection includes DP/SP general-cloud interface tests across
eight combinations of homogeneous/cloudy preparation, LW scattering/absorption
and SW delta scaling, with non-unit/strided column sections.

The pre-fix benchmark (34232795) measured 0.112658 s GPU versus 0.107236 s
CPU NPROMA 8, but is only a trial: it did not contain the absorption-only
mapping fix. The corrected-binary results follow.

### Corrected general-cloud residency (34234530 / 34234856)

Full-node medians, same 128-core / four-A100 workload and methodology:

| Configuration | Seconds |
| --- | ---: |
| CPU NPROMA 8 | 0.107773 |
| CPU NPROMA 32 | 0.143306 |
| GPU NPROMA 32 | 0.727285 |
| GPU NPROMA 1024 | 0.114267 |
| GPU NPROMA 32, resident tile 1024 | 0.111010 |
| GPU NPROMA 1024, resident tile 1024 | 0.115371 |

Results: `/perm/nams/opt/opencode-v2/ecckd-tc-node-34234530/results.json`.
Best GPU improves 29.1% from 0.156475 s, and is 3.0% slower than CPU NPROMA 8.
This is near-parity, not a demonstrated GPU speedup. Logical NPROMA 32 still
requires resident 1024-column execution tiles; ordinary NPROMA 32 is far slower.
Maximum saved CPU/GPU error remains 3.72187e-7 W m-2. Across the 16 first-group
GPU shard files the largest change from the preceding milestone is
5.01377e-13 W m-2, rather than exact bit identity.

The expanded DP/SP general-cloud interface tests pass all eight mode
combinations and a dedicated zero-extent scattering-output case (34234856).
The integrated regression remains 80/82 with unchanged SP exceptions, and
resident blocking 42/42 with identical DP/SP saved baselines (34233683).
Refreshed separate component attribution (34235262) is in
`/perm/nams/opt/opencode-v2/ecckd-tc-components-34235262/`.
Mean per-rank inclusive host elapsed costs are now gas optics 14.71 ms,
cloud optics 2.95 ms (down from 50.73 ms), LW 40.61 ms and SW 32.46 ms.
LW adding GPU kernel time is 2.10 ms; cloud-layer optics 12.25 ms.
The LW `download` range remains a synchronization wait, with zero GPU copy
time. Driver upload is 13.30 ms host elapsed / 8.15 ms GPU copies.
These attribution values include waits and are not production timing samples.

Fresh CPU validation of the current implementation uses NVHPC 24.5, Release
`-O3 -Mrecursive`, OpenMP ON with four threads, both precisions and unchanged
bit-identity comparisons: the established 64-test CPU selection passes 64/64.
Build: `/perm/nams/opt/opencode-v2/ecckd-tc-final-cpu-validation`;
log: `/perm/nams/opt/opencode-v2/ecckd-tc-benchmark-5eb7eba/final-cpu-validation-tests.log`.

### Remove unused host mixing-ratio download (34236824 / 34237009)

OpenACC absorption reads bulk gas mixing ratios on device. Host unit checks
and concentration scaling access metadata only, so downloading the mixing
array at this boundary is unnecessary. The integrated DP/SP interface test
now poisons its host mixing ratios before resident execution and still
reproduces the default optical outputs.

Selected A100 regression passes 80/82 with unchanged SP exceptions; resident
blocking passes 42/42. Saved DP/SP baselines and the 16 first-group full-node
GPU shard outputs are identical to general-cloud residency.

Full-node medians: CPU NPROMA 8/32 = 0.106464 / 0.142858 s; GPU ordinary
32/1024 = 0.716279 / 0.111000 s; GPU logical 32/1024 with resident 1024-column
tiles = 0.109955 / 0.116254 s.
Results: `/perm/nams/opt/opencode-v2/ecckd-tc-node-34237009/results.json`.
The small GPU improvement leaves a 3.3% gap to this job's CPU NPROMA 8;
still near-parity rather than a demonstrated speedup. Maximum saved CPU/GPU
error remains 3.72187e-7 W m-2.

### Resident ecCKD temperature preparation (34239959)

Resident optical calls now prepare pressure-weighted full-level temperatures
on device using the original expression/order. Default callers retain the
host interpolation and its vectorization convention. Concentration scaling
still reads only host metadata. The OpenACC radiation interface no longer
downloads pressure/temperature for ecCKD preparation; all dependencies stay
ordered in queue 1. OpenMP-target retains its host bridge.

A100 selected regression passes 80/82 with unchanged SP exceptions and all
42 resident blocking cases. Saved DP/SP baselines are identical to the
preceding milestone. Integrated non-unit-start tests additionally poison
host pressure, temperature, skin temperature and albedo; resident absorption
and Planck outputs still reproduce their default references.

The clean-revision confirmation matrix, rebuilding both CPU and GPU benchmark
targets from the same committed source, is recorded at the top of this document.

The existing McICA g-point GPU path provides useful patterns: persistent
block scratch, column/g-point recurrences, and explicit `GANG VECTOR` mapping
for column/level diagnostics. In the 128-column SW Nsight capture, automatic
mapping used 17,664 gangs of 128 threads for diagnostics (186 registers/thread),
versus only 32 gangs for the recurrence (117 registers/thread). The diagnostics
mapping is now explicit `GANG VECTOR COLLAPSE(2)`, retaining serial g-point
summation. The combined corrected A100 run (34189436) passed 76/78 tests, with
only the known SP SW failures; CPU OpenMP regression passed 64/64 with four
threads. Full-node timings and the new launch layout still need measurement.

`test/benchmark_tripleclouds_node.py` prepares four verified, disjoint input
shards (4,240 columns each), runs one process per GPU, checks device execution
and actual CPU thread count, and reconstructs outputs for comparison. It uses
five process groups, one warm-up plus nine measured iterations per group.
GPU processes synchronize outside each timed interval; node time is latest
completion minus earliest start using a shared POSIX monotonic clock.
Fortran `SYSTEM_CLOCK` epochs differed between processes in the local barrier
test, so those absolute timestamps must not be used for node makespans.
The corrected two-process clock/barrier test had 0.135-0.141 ms start skew
and identical outputs; five Python sharding/timing/numerical-gate tests pass.
The earlier per-process elapsed durations are unaffected by clock epochs.
The GPU partition rejects `--exclusive`; the full-node job instead requests
128 physical cores, all four GPUs and all memory (`--mem=0`) on the
non-oversubscribing `gpu_debug` partition. The `par` partition has no GPUs.

Job 34192174 (`ac6-300`) verified allocation of all 256 logical CPUs/128
physical cores, four GPUs and 480,000 MB memory. The CPU cases completed
45 measured iterations each: NPROMA=8 median **0.107835 s** (range
0.106148-0.110560), NPROMA=32 **0.143320 s** (0.141843-0.145424).
All saved CPU numeric outputs were identical across both cases/process groups.
Its GPU result is **rejected**: CMake selects a separate `_gpu` driver that
did not yet contain the new barrier, device probe or shared-clock bounds.
The fail-closed harness detected this; no full-node GPU/CPU ratio is reported.
Artifacts are `/perm/nams/opt/opencode-v2/ecckd-tc-node-34192174/`.

Both driver variants now share `driver/ecrad_benchmark.h`. The next matrix
also tests the existing full-pipeline gather/run/scatter path, adapted from the
McICA tiled drivers: logical GPU NPROMA remains 32/1024, while execution tiles
are 1024 columns and model fields stay resident. Inputs are still refreshed and
outputs published inside each timed iteration. The benchmark has six cases
(two CPU, two ordinary GPU and two tiled/resident GPU), all with five process
groups and nine post-warm-up samples. GPU host binding follows topology:
on `ac6-300`, GPU0/1/2/3 are local to physical cores 32/0/96/64, not 0/32/64/96.
The Python harness has six passing tests including this nontrivial ordering.
The corrected selected-GPU-driver preflight (34197024) reports device 0 and
three shared-clock bounds, with resident execution enabled. The existing
blocking checker then passed **42 DP/SP cases**, covering singleton, odd,
partial and oversized blocks, repeated calls, execution batches of 2/32
logical blocks and resident model fields. All saved within-GPU numeric
differences were zero. Results are in
`/perm/nams/opt/opencode-v2/ecckd-tc-meridian-validation-34197024/`.

## Status

The current implementation is a **hybrid baseline**, not a full GPU port.
The OpenACC interface and Tripleclouds solvers offload several calculations,
but retain host preparation and diagnostics and use extensive staging between
device kernels and host code. The details and validation are recorded below.
The explicit transfers are a correctness bridge, not a performance solution.

The new block LW path covers cloud scattering/absorption with no LW aerosol
scattering, dispatches adding and sweeping over columns/g-points, and computes
broadband/spectral diagnostics and derivatives on device. The existing aerosol
scattering path remains as fallback. Corrected A100 regression passed 76/78
(34189436), with only the known SP SW failures. The first candidate failed DP
derivative comparisons: in all-clear columns, the host's skipped cloudy sweep
leaves the TOA spectrum as its derivative weighting input. The optimized path
now preserves that historical behavior rather than silently fixing the science.
The array LW scattering formula and its thin-layer branch are unchanged.
The isolated block sweep passed both precisions (34190834), including non-unit
starting columns, different cloud tops, clear transitions and all-clear columns.

Known numerical TODO: `SHORTWAVE_STABILITY_TODO.md` tracks the accepted
single-precision GPU clear-region deviations and the opt-in stable-formula
work. Existing comparison tolerances remain unchanged.

Completed milestones:

- `7db370a`: add ecCKD/Tripleclouds tests for band-indexed cloud and aerosol
  optics and for longwave absorption without cloud scattering.
- `656a1b1`: stage host computations in the accelerator pipeline and forward
  the accelerator flag to ecCKD gas-unit conversion.
- `71abbfa`: synchronize solar zenith angle and seeds for host McICA fallback.

## Validation so far

- NVHPC 24.5, OpenACC, NVIDIA A100, single and double precision, standalone
  replacements for FIAT, FIELD_API disabled, host OpenMP disabled,
  `ENABLE_BITIDENTITY_TESTING=ON`.
- 96 selected GPU-build CTest tests passed, covering ecCKD/Tripleclouds,
  ecCKD/McICA, default RRTMG/McICA, RRTMG/Tripleclouds, no aerosol,
  absorption-only cloud optics, per-band optics, accelerator gas metadata
  and flux range tests. This includes available reference and driver
  comparisons, with their existing tolerances.
- 64 selected CPU-build tests passed across both precisions for the relevant
  Tripleclouds and cloud-optics configurations.
- The in-progress OpenACC ecCKD table lifecycle passed 98 selected A100
  tests, including two new device tests checking nested tables and repeated
  create/delete. Absorption and Planck calculations are still host-side in
  the production path.
- A separate OpenACC Planck interpolation kernel passes a synthetic exact
  comparison with the host routine in both precisions, including interpolation
  and low/high-temperature extrapolation. It is not yet used in production.
- An experimental OpenACC absorption/Rayleigh kernel passes synthetic
  comparisons against the host routine in both precisions for all four
  concentration-dependence modes, varied lookup tables, optional scaling,
  zero concentration and non-unit starting columns. A real-table test passes
  for the default SW and LW ecCKD models in both precisions. On the A100,
  maximum absolute optical-depth errors in the double-precision test were
  1.14e-13 (SW) and 1.42e-13 (LW); both single-precision maxima were zero.
- The OpenACC production interface with the new absorption kernel passed
  98 selected A100 tests, including ecCKD/Tripleclouds and ecCKD/McICA
  reference and driver comparisons. It currently stages results back to
  the host for remaining optics work and then back to the device; it is not
  a performance endpoint.
- General cloud optics coefficient tables and the accumulation kernel are
  integrated into the OpenACC path. 102 selected A100 tests passed, including
  repeated table create/delete and scattering/absorption-only device tests.
  Water-path preparation and final scaling remain host-side with transfers.
- The Tripleclouds region integration passed 104 selected A100
  tests in both precisions, including isolated gamma and lognormal region
  comparisons and end-to-end reference comparisons. A separate test of its
  data-region pattern passed with initially unmapped input arrays; direct
  host-only solver calls have not been tested. Overlap and both
  radiative-transfer solvers remain host-side.
- A three-region overlap kernel passes A100/CPU comparisons in both
  precisions for alpha and beta overlap. Its hybrid integration into the
  Tripleclouds preparation paths passed 108 selected A100 tests and 92
  selected CPU-build regression tests. The main solvers still run on the host.
- A longwave clear-sky, absorption-only device kernel passes isolated
  CPU/GPU comparisons of layer sources and fluxes in both precisions.
  Hybrid production integration passed 110 selected A100 tests; its
  intermediate arrays are copied back to the host for the remaining solver.
  The selected CPU-build regression passed 92/92 tests.
- An absorption-only cloudy longwave layer kernel passed isolated A100
  comparisons against the CPU in both precisions. Hybrid integration passed
  110 selected A100 tests, including after making its band mapping
  independent of unrelated configuration staging changes.
  The selected CPU-build regression passed 92/92 tests. Cloud-scattering
  and the multi-region adding calculation remain on the host.
  For the standalone `ecckd_tc_no_lw_scattering` output, direct CPU/GPU
  comparison found zero maximum differences in the reported DP flux fields;
  SP broadband LW up/down maxima were 4.28e-4/3.36e-4 W m-2 and SW
  up/down maxima were 6.11e-4/1.96e-3 W m-2. These are end-to-end
  differences, not isolated errors attributable to this kernel.
- The separate SPARTACUS/cloudless investigation changes were stashed.
  With those changes absent, 58 selected Tripleclouds A100 tests passed.
- A bottom-up longwave three-region adding kernel passes isolated CPU/GPU
  comparisons in both precisions. Initial per-column staged integration
  passed 72 selected A100 and 64 CPU regression tests. The
  subsequent flux sweep and diagnostics remain on host.
  The initial DP test exposed mixed-precision test module resolution; an
  isolated module directory fixed the issue.
  Direct standalone CPU/GPU broadband LW comparisons for `ecckd_tc`,
  `ecckd_tc_no_lw_scattering`, and `tripleclouds` found maximum up/down
  differences respectively of 0/0, 0/0, and 0/4.77e-7 W m-2 in DP;
  SP maxima were 4.28e-4/3.36e-4, 4.28e-4/3.36e-4, and
  2.75e-4/1.68e-4 W m-2. These are end-to-end differences.
- A downward longwave flux-sweep kernel passed isolated A100/CPU
  comparisons in both precisions. Per-column staged integration passed
  72 selected A100 and 64 selected CPU tests. Direct standalone broadband
  LW differences for the three cases above remained unchanged. Broadband
  and spectral diagnostics remain on the host.
- A clear-region shortwave two-stream kernel passed isolated A100/CPU
  comparisons in both precisions. Integrated SP runs exceeded the existing
  0.002 W m-2 per-band driver comparison threshold (0.002075 W m-2).
  Direct SP CPU/GPU broadband differences reached 0.00971 W m-2 in the
  per-band case. SP therefore retains host clear-region optics pending
  investigation at that milestone; DP per-column staged integration passed 74 selected A100
  tests. The CPU build passed 64 selected regression tests. Direct standalone
  DP broadband shortwave outputs matched CPU for `ecckd_tc`, its per-band
  variant, and `tripleclouds`; maximum SP broadband differences with the
  fallback were 0.00220 W m-2 across those cases.
- Initial -O0 and no-FMA diagnostic results were invalid: source compile
  flags for the Tripleclouds file were overwritten by inline flags, so SP
  used the host fallback. With corrected flags verified in `build.ninja`,
  both SW and two-stream files at `-O0` and the SP GPU path enabled, the
  two per-band SP driver comparisons failed at 0.00390625 W m-2. Corrected
  -O3 GPU no-FMA testing gave the same maximum and failures. Both all-sky
  and clear-sky net fluxes differ, with maxima at column 14 near the surface.
  Temporary instrumentation compared GPU layer optics with the CPU
  routine using identical inputs within each driver. For standalone column
  14 (mu0=0.705602), diffuse reflectance/transmittance maxima were about
  1.9e-7/4.2e-7, while direct reflectance/direct-to-diffuse maxima were
  2.8e-5/2.5e-4 and direct transmission 6.0e-8. The apparent sensitivity
  of the direct-beam formula near its denominator singularity was examined.
  At its largest direct-to-diffuse discrepancy (g-point 13, level 70),
  optical depth is 3.02e-4 and 1-(k*mu0)^2 is 2.41e-4; the host is clamped
  to zero while the GPU gives 2.544719e-4. Re-evaluating the same equations
  in double precision using the exact captured SP inputs gives 7.610868e-5,
  supporting cancellation sensitivity. This is a diagnostic comparison,
  not a validated replacement algorithm.
  After removing the instrumentation and diagnostic flags, the normal
  NVHPC 24.5 OpenACC build passed 74/74 selected A100 tests in both
  precisions (job 33879981) with the SP host fallback. Subsequently, SP
  offload was enabled by request with the known deviations accepted. The
  fresh A100 run (job 33885092) passed 72/74 selected tests; the two SP
  per-band IFS driver comparisons failed at 0.0020752 W m-2 against the
  unchanged 0.002 W m-2 threshold.
  At that milestone cloudy shortwave layers and adding remained on the host.
- A separate NVHPC 24.5 CPU-only release build passed 92 selected regression
  and reference-comparison tests across both precisions.
- The full A100 CTest run on `a69ee1f` failed 26 of 216 tests: SPARTACUS
  executions (including CUDA illegal-address failures in RRTMG runs and
  ecCKD/SPARTACUS failures) and cloudless numerical comparisons. These were
  outside the earlier selected subset. A same-configuration A100 run of
  pre-port baseline `5586411` reproduced 22 of those failures. Four
  ecCKD/SPARTACUS IFS and blocked-IFS executions (both precisions) passed
  there but initially failed on this branch with host-created cloud-size
  fields absent from the device. With the synchronization fix, all four
  executions pass again; a device test also checks mapped and unmapped
  cloud-size fields in both precisions. The baseline ecCKD/SPARTACUS
  comparisons are documented as not currently correct, so these results
  do not establish scientific agreement for SPARTACUS. The selected CPU
  regression was rerun after the fix and passed 92/92 tests.
- Further investigation identified missing device mappings for the reordered
  g-point lookup arrays used by RRTMG/SPARTACUS. An uncommitted mapping
  change eliminated the observed CUDA illegal-address failures in the 50-test
  SPARTACUS/cloudless subset, leaving 8 failures: three standalone
  double-precision SPARTACUS runs with nonphysical output and five cloudless
  comparisons. The SPARTACUS comparison tests are expected failures and
  do not establish correctness. An uncommitted cloudless host-staging change
  passed 54/54 selected A100 tests, including cloudless reference comparisons.
  An analogous SPARTACUS staging change allowed all 88 selected
  SPARTACUS/cloudless/ecCKD-Tripleclouds CTest tests to complete, but
  SPARTACUS comparisons are marked expected failures. Inspecting the
  raw IFS-versus-standalone comparisons shows substantial remaining errors:
  for ecCKD/SPARTACUS, maximum net longwave differences were 0.0447 W/m2
  (DP) and 488.77 W/m2 (SP), and maximum net shortwave differences were
  about 0.2835 W/m2 in both precisions. These results are not validated.
- The full A100 CTest suite reports 218/218 passing with these uncommitted
  changes, but includes inverted expected-failure SPARTACUS comparisons;
  it must not be interpreted as numerical validation of those cases.
- An NVHPC 24.5 CPU-only SPARTACUS/cloudless run reports 50/50 tests
  passing, again including expected-failure SPARTACUS comparisons. Its raw
  single-precision ecCKD/SPARTACUS IFS-versus-standalone net-longwave
  difference is 488.92 W/m2, close to the GPU-build value of 488.77 W/m2.
  Separately comparing CPU and GPU builds for the same standalone input
  reveals a maximum net-longwave difference of 8.3129 W/m2 in single
  precision (column 19, half-level 113, one-based), versus 2.8502e-7 W/m2
  in double precision. The cause of this precision-dependent difference
  remains unknown; the staging changes remain uncommitted.
- The same standalone CPU/GPU comparison for single-precision
  RRTMG/SPARTACUS shows far larger differences, including 397 W/m2 in
  clear-sky net longwave and 1128 W/m2 in clear-sky net shortwave flux.
  Thus removing the illegal-address error did not make this configuration
  numerically correct, even for clear-sky diagnostics.
- OpenMP offload, multiple simultaneous host threads, reversed vertical input,
  additional compiler families and performance have not been validated.

The branch is not production-ready: full-array transfers in the hybrid bridge
need particular scrutiny for simultaneous calls on shared objects.

## Provisional benchmark

On 2026-11-26, job 33898230 ran the hybrid baseline `5eb7eba` on
`ac6-301` (A100-SXM4-40GB, AMD EPYC 7742), NVHPC 24.5 Release, DP,
standalone FIAT replacements, OpenACC only for GPU, host OpenMP disabled.
The blocked IFS driver used 16,960 columns, 137 levels, NPROMA=200,
ecCKD/Tripleclouds, general cloud and aerosol optics, spectral diagnostics
and LW derivatives. The reference input SHA-256 was
`214b418cccfaac72b2f772eb7a8135ac8e8f8a2719fed96764d6caef51d5cb89`.
Each process ran two iterations including one warm-up, with one host thread,
sequentially on the allocated node. Process elapsed times including setup and
I/O were 82.58 s CPU and 1011.13 s GPU; these are **not** the guide's primary
iteration metric. The GPU driver's own per-iteration total was 504.10 and
503.16 s, including block transfers. An intended synchronized timer was
accidentally omitted by ecbuild from this pilot, and a corrected timed run is
pending; no performance ratio is claimed from these process times.

The corrected instrumented run (job 33899139, `ac6-300`, same A100/EPYC
model, workload and block size) used `ECRAD_Fortran_FLAGS` with `-O3
-Mrecursive -DECRAD_BENCHMARK` and additionally `-gpu=cc80` for GPU.
The actual preprocessed drivers contain the timer. After one warm-up,
one measured iteration took **10.783 s CPU and 509.140 s GPU**. The timer
surrounds the blocked radiation loop; the GPU timer waits before and after
and includes per-block transfers. This is a single preliminary sample, not
the five-process/nine-iteration protocol or a kernel-only measurement. The
GPU hybrid is approximately 47 times slower in this sample; do not interpret
this as the performance of a completed port. The corrected run's saved
outputs were finite with matching variable names; maximum LW/SW flux
differences were 8.71e-8/3.73e-7 W m-2.

The first optimization, bounded Planck batching, was measured with the same
instrumented build settings and workload on the same node (job 33908929).
Its single post-warm-up GPU iteration took 503.993 s versus the baseline's
509.140 s. All saved numeric outputs were finite and identical to the baseline.
The approximately 1% difference is not statistically established; substantial
other staging remains. No transfer-time attribution was measured.

The subsequent all-layer SW cloudy-optics staging (job 33914653, same node
and workload) took 465.799 s for its single post-warm-up GPU iteration,
about 7.6% less than the 503.993 s Planck-batched sample. All saved numeric
outputs were finite and identical to that preceding GPU run. This remains a
single-sample comparison, without transfer attribution.

All saved numeric outputs were finite and variable names matched. Maximum
CPU/GPU absolute differences were 8.71e-8 W m-2 for LW flux fields and
3.73e-7 W m-2 for SW flux fields; LW derivative differed by at most 2.96e-10.
The full configuration, logs, outputs and build directories are retained under
`/perm/nams/opt/opencode-v2/ecckd-tc-benchmark-5eb7eba/`. These results
describe the hybrid baseline, not a completed GPU port.

On 2026-11-27, corrected LW column scattering plus whole-column SW downward
propagation/overlap (job 34178645, `ac6-309`, same hardware model, compiler,
workload and NPROMA=200) gave post-warm-up GPU times of **37.7106, 37.8492,
37.7432 s** in three separate processes, each with one warm-up and one
measured iteration. Median **37.7432 s** is 12.34 times faster than the
historic single 465.799 s sample. A CPU process in the same allocation
measured **10.8363 s** after warm-up, so this GPU candidate is still **3.48
times slower than one CPU thread**, not at CPU parity. The old and new GPU
timings are not a paired same-node repeated experiment; only the new GPU
measurement has three process samples.

All saved numeric fields in all three GPU outputs were finite and identical
to `gpu-sw-column.nc`. Versus the same-allocation CPU output, the maximum
saved LW/SW flux differences remain 8.71e-8/3.73e-7 W m-2, and the maximum
LW derivative difference is 2.96e-10. Logs and results are
`cpu-column-sweeps.*`, `gpu-column-sweeps-{1,2,3}.*` in the benchmark directory.
These measurements predate the block-wide SW candidate and do not establish
its correctness or performance.

The block-wide SW implementation (`83ce1dd`, job 34183367, `ac6-309`,
same workload and NPROMA) measured **14.9393, 14.9274, 14.9361 s** after
one warm-up in each of three processes: median **14.9361 s**, 2.53 times
faster than the 37.7432 s column-staged median and about 31 times faster
than the old single 465.799 s sample. It is still 1.38 times slower than
the preceding same-node one-thread CPU measurement of 10.8363 s; the CPU
was not rerun in this job. All saved outputs were finite in all three
processes. LW outputs/derivative are identical to the preceding GPU run;
the maximum SW change is 7.82e-14 W m-2. The executable SHA-256 before
and after the job was
`0091f0b048cfb13c8608ebf03de10b67a5996ed89dbef8777ed4862f4b9cdbf7`.
The binary was preserved as `ecrad_ifs_blocked_dp-sw-block-baseline` in the
benchmark directory before further benchmark builds.

This job also generated a full two-iteration Nsight capture:
`nsys-sw-block.nsys-rep`, `nsys-sw-block.sqlite` and
`nsys-sw-block-stats.csv` in the benchmark directory. Profiling timings
are not used as benchmark samples. Unlike the earlier 10-second window,
this profile covers setup and both full iterations, so raw call totals
must not be compared directly. LW adding and downward-sweep kernels now
account for 45.2% and 29.1% of GPU kernel time (33,920 and 32,476 launches);
the fused SW recurrence has only 340 launches. LW per-column dispatch and
staging are the next targets. Total CUDA API host-copy times are 6.203 s
HtoD and 4.102 s DtoH over the full capture, and stream synchronization is
7.201 s. These are overlapping/inclusive timings, not exclusive wall costs.

### Nsight Systems staging profile (2026-11-27)

Job 34177063 profiled `6d7ea5a` with Nsight Systems 2024.1.1 on
`ac6-309` (A100-SXM4-40GB), using the existing instrumented Release DP
benchmark and the same 16,960-column/NPROMA=200 workload. Command:

```sh
nsys profile --trace=cuda,openacc,osrt --sample=none --cpuctxsw=none \
  --delay=30 --duration=10 --kill=none --force-overwrite=true \
  --output=nsys-6d7ea5a ecrad_ifs_blocked_dp config.nam INPUT OUTPUT
nsys stats --report cuda_api_sum,cuda_gpu_kern_sum,cuda_gpu_mem_time_sum,openacc_sum \
  --format csv nsys-6d7ea5a.nsys-rep
```

Artifacts are in `/perm/nams/opt/opencode-v2/ecckd-tc-benchmark-5eb7eba/`:
`nsys-6d7ea5a.nsys-rep`, `nsys-6d7ea5a.sqlite`,
`nsys-baseline-stats.csv`, and the job/driver logs. The bounded capture is
from the first iteration, not an end-to-end timing run. The profiler detaches
after the capture; the batch job did not retain a complete driver output.

In this window, the CUDA API summary reports 514,232 HtoD copies, 221,662
DtoH copies, 121,835 stream synchronizations and 40,884 kernel launches.
HtoD/DtoH API calls account for 2.174/3.492 seconds of host API time.
GPU kernels total approximately 0.217 seconds; GPU copies total 1.227 seconds.
These totals can overlap and must not be added to estimate wall time.
The OpenACC events are nested and likewise must not be summed as exclusive
times. The dominant call sites are:

- SW per-layer downward staging: about 29,800 calls; 3.678 seconds entering
  and 3.876 seconds exiting its data region (inclusive event durations).
- LW per-region scattering staging: 9,762 calls; 0.312/0.789 seconds entering/
  exiting its data region.

This identifies call granularity and synchronous staging, rather than raw
two-stream kernel throughput, as the immediate optimization targets. Batch
both paths across layers before tuning arithmetic or launch configuration.
The historic CPU number is **one CPU thread**, not a fully occupied CPU node;
full-node CPU scaling remains a separate benchmark requirement.

## Next milestones

In progress after the staging profile:

- LW adding now retains its layer optics and complete adding result on device
  through the downward sweep. Only the cloud-top slice is downloaded for the
  host above-cloud calculation; the full result is no longer downloaded and
  reuploaded between the two kernels. A100 regression passed 76/78 (job
  34185358), with the same two SP SW failures at 0.0020752 W m-2. This changes
  no arithmetic or CPU code. Repeated full-input timing is pending.
- A block-wide SW path dispatches optics over columns/layers/g-points and
  fused adding/downward recurrences over columns/g-points. It retains scratch
  on device, including overlap conversion, broadband and spectral diagnostics;
  only final diagnostics return to the host bridge. Batches currently contain
  up to 128 columns to bound scratch independently of the caller's block size.
  This cap and the input NPROMA need performance tuning: 128 x 32 SW g-points
  still supplies relatively few independent recurrence threads on an A100.
- The focused block test compares against the preceding column kernels in both
  delta-scaling modes with non-unit first column, clear/cloudy transitions,
  low sun and nighttime. CPU regression passed 64/64. GPU job 34182332
  passed 76/78, including the new block test in both precisions; the only
  failures remain the two accepted SP driver comparisons at 0.0020752
  W m-2. Executable hashes match before/after the suite. The new
  three-process timing/Nsight results are recorded above.
- Direct saved CPU/GPU net-flux comparisons after block SW dispatch over
  `ecckd_tc`, `ecckd_tc_bands` and RRTMG `tripleclouds` give maxima of
  7.66e-9 W m-2 LW and 1.03e-8 W m-2 SW in DP; SP maxima are 4.58e-4
  W m-2 LW and 0.010743 W m-2 SW (clear sky). These are consistent with the
  previous maxima; no tolerances or reference files were changed. Saved
  standalone broadband, spectral and canopy fields were also checked for
  finite values; some standalone fields use float32 NetCDF storage even in
  the DP build, so the double-stored net fields are the more sensitive check.
- `test/ifs/compare_tripleclouds_outputs.py` reports all numeric saved-field
  absolute differences and rejects non-finite outputs. It complements, not
  replaces, the existing numerical CTest comparisons and their tolerances.
- The first uncorrected LW candidate's full-input output
  (`gpu-lw-column.nc`, job 34177775) is rejected: maximum net-LW discrepancy
  from the preceding GPU output is 91.29 W m-2. Do not use its timing.
  The corrected candidate is being measured separately.
- Remaining structural work includes block-wide LW dispatch and diagnostics/
  derivatives, removal of the top-level host optics/flux bridges, batch-size/
  NPROMA tuning, and concurrency validation. No CPU parity is claimed.

- LW scattering now batches the cloudy regions/layers of each column, retaining
  the original array two-stream routine and its thin-layer branch. Scratch
  memory is bounded to one column. Focused tests cover zero/thin optical depths,
  mixed clear/cloudy layers and repeated columns in both precisions. The
  integration explicitly excludes the pseudo-layer at index 0 from its mask:
  regression caught an initial off-by-one slice, which was corrected before
  accepting the change. CPU regression passed 64/64; the corrected combined
  column-staging GPU run passed 74/76 (job 34178327), with only the two known
  SP per-band SW failures at 0.0020752 W m-2. Combined timing is recorded above;
  this is still a per-column staging optimization.
- The SW downward sweep now retains all levels' state and performs overlap
  on device, returning profiles once per column for the original host
  diagnostics. Its unit test compares with the preceding layer kernel and
  host overlap, with clear diagnostics enabled/disabled. Combined CPU/GPU
  regression and full-input numerical/performance results are recorded above.

In progress: a per-layer staged GPU implementation of shortwave cloudy
optics passed isolated A100 comparisons for both precisions and both
delta-scaling settings (job 33887263). The selected integrated A100 suite
passed 72/74 tests (job 33886785); the two previously accepted SP per-band
driver comparisons reached 0.0020142 W m-2 versus 0.002 W m-2. The CPU
regression passed 64/64. Direct standalone CPU/GPU comparisons over
`ecckd_tc`, `ecckd_tc_bands` and `tripleclouds` found maxima for net SW and
clear net SW of 1.02e-8 and 1.03e-8 W m-2 in DP, and 0.00910 and
0.01075 W m-2 in SP, respectively. These are end-to-end differences, not
isolated errors of the cloudy kernel. This per-layer staging is not a
performance endpoint.

- Clear-sky shortwave bottom-up adding is staged on the GPU per column.
  The isolated A100 check passed in both precisions (job 33888827), the
  CPU regression passed 64/64, and the integrated GPU suite passed 72/74
  (job 33888568), with the same two accepted SP per-band comparisons at
  0.0020142 W m-2. Direct standalone CPU/GPU net-SW maxima remained
  approximately 1.03e-8 W m-2 DP and 0.01075 W m-2 SP across the three
  previously listed cases.
- All-sky shortwave bottom-up adding, including overlap, is also staged
  per column. The isolated A100 recurrence check passed both precisions
  (job 33889653), the CPU regression passed 64/64, and the GPU suite passed
  72/74 (job 33889256), with the same two accepted SP per-band comparisons
  at 0.0020752 W m-2. Direct CPU/GPU net-SW maxima across the three cases
  remained about 1.03e-8 W m-2 DP and 0.01075 W m-2 SP.
- Shortwave downward layer propagation is staged per layer on the GPU,
  while overlap conversion and diagnostics remain on the host. The isolated
  clear/cloudy test passed both precisions (job 33890750), the CPU suite
  passed 64/64, and the GPU suite passed 72/74 (job 33890163) with the same
  accepted SP per-band failures at 0.0020752 W m-2. Direct standalone
  CPU/GPU differences remained at the preceding maxima.
- ecCKD half-level and surface Planck interpolation now uses the existing
  GPU kernel with contiguous per-column staging. The selected A100 suite
  passed 78/80 (job 33891285), with the two accepted SP SW per-band
  comparison failures; CPU regression passed 64/64. Across the three
  ecCKD/Tripleclouds standalone configurations, direct CPU/GPU net-LW
  differences were at most 2.28e-13 W m-2 DP and 4.58e-4 W m-2 SP.
  A dedicated non-unit-starting-column test for this Planck staging and
  staging/performance reduction remain outstanding.
- Surface-emission emissivity scaling is now applied on the GPU to the
  staged Planck result. CPU regression passed 64/64; 78/80 selected A100
  tests passed (job 33893622), with the same accepted SP SW comparisons.
  Direct ecCKD/Tripleclouds net-LW differences stayed below 2.28e-13 W m-2
  DP and 4.58e-4 W m-2 SP in the three standalone cases.
- Shortwave absorption and Rayleigh optical depths are combined on the GPU
  before the host handoff. CPU regression passed 64/64, and 78/80 selected
  A100 tests passed (job 33894284), with the same two accepted SP per-band
  failures. Direct standalone net-SW differences were unchanged from the
  preceding milestone (up to 1.03e-8 W m-2 DP and 0.01075 W m-2 SP).
- Incoming ecCKD solar irradiance, including the solar-cycle multiplier, is
  calculated on the GPU and staged back to the host. Isolated table tests
  passed in both precisions; CPU regression passed 64/64 and A100 regression
  passed 78/80 (job 33894971), with the same accepted SP SW failures.
- Planck interpolation and surface emissivity scaling now stage bounded batches
  of up to 32 columns instead of staging each column separately. CPU
  regression passed 64/64 and A100 regression passed 78/80 (job 33898542),
  with the same accepted SP SW failures. A DP blocked-driver run with
  NPROMA=65 (job 33903221) exercised two full Planck batches and a partial
  batch per full block; all saved values were finite and CPU/GPU LW flux
  differences were at most 8.71e-8 W m-2. The driver processed the full
  16,960-column input despite its requested column subset, so this is not a
  non-unit gas-optics starting-index test. That dedicated test remains needed.
- Shortwave cloudy optics now stages the layers of each column together rather
  than staging each cloudy layer separately. The isolated all-layer versus
  per-layer comparison passed on A100 in DP and SP for both delta-scaling
  modes and mixed clear/cloudy layers (job 33914616). CPU regression passed
  64/64 and A100 regression passed 78/80 (job 33911036), with the two
  previously accepted SP SW failures. The preliminary full-input timing is
  recorded above.
- Longwave scattering port caution: `calc_ref_trans_lw_scalar_omp` uses a
  different branch below optical depth 1e-8 than the CPU array routine
  `calc_ref_trans_lw`; the scalar helper must not be substituted blindly.
  Preserve the array routine's small-optical-depth behavior or explicitly
  validate and document any change, including zero and boundary cases.
- The longwave cloud-scattering layer path now calls the array
  routine on the GPU with per-region staging. Its A100 thin-layer unit test
  passed in both precisions (job 33893246); the selected integrated suite
  passed 78/80 (job 33892715), with the two accepted SP SW comparison
  failures. CPU regression passed 64/64; standalone direct CPU/GPU net-LW
  differences across ecCKD and RRTMG Tripleclouds cases were at most
  7.66e-9 W m-2 DP and 4.58e-4 W m-2 SP. Region-level staging remains.

After the full target port is complete, perform a single-node CPU versus GPU
performance comparison using the methodology in `../ecrad-dev/how_to_benchmark.md`
as a guide, adapted to ecCKD/Tripleclouds. Record exact revisions, hardware,
compiler/build options, workload and precision, CPU core/thread placement,
GPU allocation, warm-up, repetitions, synchronized timing boundaries and
numerical agreement. Include end-to-end time and transfer/staging costs; do
not claim speedup until the hybrid staging bottlenecks have been assessed.

1. Port the remaining ecCKD calculations and verify intermediate optical properties against
   the hybrid implementation, both precisions and relevant gas modes.
2. Port general cloud optics, including its coefficient data lifecycle and
   scattering, absorption-only, per-band and per-g-point paths.
3. Port Tripleclouds region/overlap preparation and LW/SW solvers, including
   clear-sky and spectral diagnostics and LW derivatives.
4. Remove unnecessary staging, test partial blocks, non-unit starting
   columns and concurrency, compare against CPU, and profile end to end.

For each milestone retain the CPU implementation and numerical tolerances,
and update this document with tests, limitations and any discrepancies.
