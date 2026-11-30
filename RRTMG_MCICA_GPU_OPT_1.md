# RRTMG + McICA GPU optimization

Branch `nams-main-gpu-opt-1` starts directly at `nams-main-gpu` (`5586411`),
not the Tripleclouds branch. No Tripleclouds physics changes are inherited.
Do not push this branch without a separate request.

## Method

- Primary precision SP; NVHPC 24.5, Release `-O3 -Mrecursive`, GPU `-gpu=cc80`.
- Compare 128 physical CPU cores with four A100s on 16,960 columns.
- CPU OpenMP on, GPU host OpenMP off. CPU native McICA NPROMA 8/32 timings
  are distinct from the matched "McICA ACC" CPU sampling reference.
- Logical GPU NPROMA stays 32; resident execution tiles vary separately.
- Materialize global `init_seed_simple` column seeds before sharding if the
  input lacks `iseed`. Preserve existing seeds; do not restart at each shard.
- Five process groups, one warm-up plus nine measured iterations. GPU node
  time is latest rank completion minus earliest start, using shared monotonic
  clocks and an iteration barrier outside the timer.
- Freeze executable and loaded ecRad/profiling-library fingerprints.
- Baseline includes ordinary GPU NPROMA 32. Every tiled/candidate saved GPU
  field must reproduce its same-precision, same-seed ordinary baseline.
  Native CPU and GPU samplers are not assumed to produce identical Monte
  Carlo realizations. Report matched CPU differences separately.
- Do not change scientific test tolerances/references or RNG consumption.
  Refresh CPU timings at milestones, not every optimization experiment.

## Numerical pilot: 35255747

One GPU, 4240-column input shard, SP, three repeated calls. Ordinary
NPROMA 32, resident tiles 1024/1536 and full-shard execution produce
identical saved numeric fields. This establishes initial tiling compatibility,
not full-node performance or a complete RNG-state proof.

Results: `/perm/nams/opt/opencode-v2/rrtmg-mcica-opt-1/pilot-35255747/`.

## Instrumentation and next experiments

`ECRAD_ENABLE_BENCHMARK=ON` adds blocked-driver execution probes, precision
markers, synchronized per-iteration timing bounds and an optional node-local
barrier. It defaults OFF. Without the benchmark macro, both drivers'
preprocessed executable/declaration text matches `5586411`.
Local benchmark helper tests: 5/5 (global/explicit seeds, exact/nonfinite
gates and makespan with start skew).

After the immutable full-node baseline, first test fusion of SW broadband
reduction with subsequent clear/cloudy weighting. Keep original sum order,
nighttime outputs and optional direct flux semantics; change no sampling.
Then profile RRTMG handoffs and recurrence/diagnostic mapping before selecting
further changes. Larger tiles may increase scratch substantially because
RRTMG has more g-points; do not assume Tripleclouds' optimal sizes transfer.

## SP full-node baseline: 35259345

128 physical CPU cores versus four A100s, 16,960 columns:

| Case | Median ms |
|---|---:|
| CPU native McICA, NPROMA 8 | 159.270 |
| CPU native McICA, NPROMA 32 | 243.618 |
| CPU McICA ACC, NPROMA 32 (numerical reference only) | 356.232 |
| GPU logical32, ordinary | 997.655 |
| GPU logical32, tile1024 | 117.124 |
| GPU logical32, tile1536 | 101.865 |
| GPU logical32, full4240 shard | 85.790 |

Full-shard speedup versus native CPU8 is 1.857x. All GPU tiled saved fields
are exact against ordinary GPU32; binaries/libraries remained unchanged.
Matched CPU/GPU SP maximum differences include LW net 0.003815 W/m2 and
SW net 0.008834 W/m2. These reports are not a new scientific tolerance or
a claim that all existing regression thresholds pass.

## SW reduction/weighting fusion: 35261266 — not adopted

Isolated candidate source and build live outside this worktree in
`/perm/nams/opt/opencode-v2/rrtmg-mcica-opt-1/sw-fusion-{source,gpu}`.
Same-node baseline/fusion/baseline runs give:

| Execution tile | Baseline ms | Fusion ms | Baseline repeat ms |
|---|---:|---:|---:|
| 1024 | 117.240 | 117.195 | 117.184 |
| 1536 | 102.057 | 102.110 | 102.074 |
| full4240 | 85.952 | 86.050 | 85.903 |

All candidate saved SP outputs are exact against the frozen ordinary
baseline. There is no measurable benefit; no physics change is adopted.
DP validation of this rejected candidate was not run.

## DP full-node baseline: 35262991

Same compiler/configuration and measurement protocol, DP execution probes:

| Case | Median ms |
|---|---:|
| CPU native McICA, NPROMA 8 | 407.439 |
| CPU native McICA, NPROMA 32 | 538.088 |
| CPU McICA ACC, NPROMA 32 (numerical reference only) | 727.011 |
| GPU logical32, ordinary | 1256.583 |
| GPU logical32, tile1024 | 161.146 |
| GPU logical32, tile1536 | 141.553 |
| GPU logical32, full4240 shard | 121.432 |

All saved tiled DP GPU outputs are exact against ordinary GPU32.
Full-shard speedup versus this run's native CPU8 is 3.355x; CPU baselines
are precision-specific and should not be substituted for one another.

## SP profiling: 35263359

Four independent profilers, NVTX-enabled baseline, full4240 shards. Saved
outputs remain exact against the frozen ordinary baseline. Profile times
are attribution only, not production benchmark samples.

Rank 0 kernel-time shares (including warm-up):

- SW total-sky sweep, source line520: 22.0%, median 16.303 ms.
- SW clear-sky sweep, source line450: 18.0%, median 13.357 ms.
- LW sweeps, lines501/477: 11.3%/7.8%.
- Cloud generator: 5.6%; SW broadband reduction: 2.2%.

The same four sweep kernels dominate on all ranks. Both SW kernels launch
128 threads/block with 182 registers/thread and no reported local storage.
The next isolated candidate tests 64 lanes for these two kernels only.
No arithmetic, recurrence, random-state or input-lifetime change is involved.
Do not adopt until paired performance and DP/SP correctness checks pass.

## SW 64-lane mapping: 35265892 — not adopted

Only the two dominant SW sweep vector lengths were changed, 128 to 64.
Saved SP outputs are exact against the frozen ordinary GPU baseline.

| Execution tile | Baseline ms | 64 lanes ms | Baseline repeat ms |
|---|---:|---:|---:|
| 1536 | 102.079 | 102.192 | 102.039 |
| full4240 | 85.922 | 85.928 | 85.931 |

No measurable benefit; DP validation of this rejected candidate was not
run. Next isolated trial assigns a column to each gang and g-points to
vector lanes, retaining 128 lanes and explicitly lane-private temporaries.
This avoids a collapsed gang spanning columns with different cloud/daylight
conditions, at the cost of idle lanes when the g-point count is below 128.

## SW column-per-gang mapping: 35267684 — not adopted

Both dominant SW sweeps use one gang per column and vectorize g-points,
with explicitly lane-private scalar temporaries. Saved SP outputs are exact.

| Execution tile | Baseline ms | Column/gang ms | Baseline repeat ms |
|---|---:|---:|---:|
| 1536 | 102.070 | 103.116 | 102.062 |
| full4240 | 85.940 | 87.331 | 85.924 |

This is slower; DP validation of the rejected candidate was not run.
The next isolated trial caps registers at 128 for the SW g-point source
only, using an NVHPC-specific source compile option. The baseline remains
unchanged. Check paired times and exact output gates before considering
adoption; register caps can trade occupancy for expensive spills.

## Register-cap trial — promising, adoption pending

The first trial (35269553) did not apply the cap: later inline-library
source options overwrote it. Discard those timings as a cap experiment.
Moving the flag after inline setup exposed device-link failures because
uncapped callees exceeded the kernel register limit. The working candidate
applies `-gpu=cc80,maxregcount:128` to the SW g-point source,
`radiation_adding_ica_sw.F90` and `radiation_two_stream.F90`, after inline
setup. Shared helper coverage means this is not strictly McICA-local.
It remains in the isolated `sw-reg128-source` worktree, not adopted here.

SP paired run 35271493:

| Tile | Baseline ms | Cap128 ms | Baseline repeat ms |
|---|---:|---:|---:|
| 1536 | 101.878 | 91.264 | 101.850 |
| full4240 | 85.822 | 74.301 | 85.717 |

DP paired run 35273264:

| Tile | Baseline ms | Cap128 ms | Baseline repeat ms |
|---|---:|---:|---:|
| 1536 | 141.138 | 128.304 | 141.149 |
| full4240 | 121.469 | 107.337 | 121.412 |

All saved benchmark outputs in both precisions are exact against their
frozen ordinary GPU references. Binary inspection confirms sm80 sweep
register counts 128/127 rather than 182. Full-shard improvements are
approximately 13.4% SP and 11.6% DP.

### Validation blocker

Full CTest on 35273264: baseline 112/180 pass, candidate 113/180 pass.
Both have many failures, including nonfinite fields, large cross-driver
differences, solver execution failures and baseline SP ecCKD/SPARTACUS
segfault. These are not explained away as Monte Carlo noise. Direct
baseline/candidate comparison finds only 49/87 produced output files fully
finite and exact; other files contain differences or invalid fields.
This suite does not establish a clean regression result, nor do matching
failure counts prove candidate safety.

Next: controlled McICA ACC runs with explicit global seeds and finite/exact
gates for both precisions, RRTMG/ecCKD, delta scaling, no aerosols and LW
scattering; standalone/IFS/blocked drivers, partial tiles and changed input
files. Retain all existing scientific thresholds and reference files.

## Controlled validation: 35276116

27/40 finite/exact baseline/candidate cases passed. The 24/24 RRTMG cases
all pass: SP/DP, standard/delta-scaling/no-aerosol configurations,
standalone and IFS drivers plus blocked NPROMA15 and resident32/tile64,
97 columns (partial blocks/tiles), three repeats, original and changed
input files in separate processes. Input `iseed` values are preserved.

The other 13 cases are not passes:

- Eight LW aerosol scattering cases abort in baseline with the explicit
  message `No support for longwave aerosol scattering on GPU`.
- Five ecCKD IFS/blocked cases fail in baseline with segfault/nonfinite
  output. Three ecCKD cases pass exactly, but this is not general ecCKD
  validation. No baseline failure was reclassified as a candidate pass.

## Opt-in A100 tuning

Defaults remain unchanged. NVHPC OpenACC builds may explicitly enable:

```
-DECRAD_NVHPC_SW_GPU_OPTIONS=cc80,maxregcount:128
```

This applies the matching compiler suboptions to the SW caller and shared
adding/two-stream helpers, after inline-library setup. It does not alter
physics, sampling, data residency, or CPU compile options. Other GPU
architectures and compiler versions are not validated. The option is
rejected without NVHPC OpenACC GPU support.

Reconfiguring the tested candidate through this cache option leaves the
SP/DP blocked executable hashes unchanged. The option is exposed for the
validated RRTMG workload, not enabled globally: full-suite and ecCKD
limitations above remain unresolved. Refresh CPU timings at this milestone
before making an updated node-speedup claim.

## Confirmed full-node milestone: 35277613

NVHPC 24.5, Release `-O3 -Mrecursive`, A100 OpenACC, opt-in
`cc80,maxregcount:128`, both precisions and bitidentity testing enabled.
128 physical CPU cores versus four A100s, 16,960 columns, five process
groups with nine measured iterations each. CPU timings were refreshed.

| Case | SP ms | DP ms |
|---|---:|---:|
| CPU native McICA, NPROMA8 | 159.381 | 404.342 |
| CPU native McICA, NPROMA32 | 243.233 | 521.869 |
| CPU McICA ACC, NPROMA32 (numerical reference only) | 355.287 | 722.089 |
| GPU logical32, execution tile1536 | 91.166 | 128.453 |
| GPU logical32, full4240 execution shard | 74.166 | 107.154 |
| Full-shard speedup versus native CPU8 | **2.149x** | **3.773x** |

All candidate saved GPU fields are finite and exact against the frozen
same-seed, same-precision ordinary GPU references. Repeated CPU outputs
are exact within their respective cases. Binary/library fingerprints
remain unchanged. Do not interpret this as native CPU/GPU sampling identity.
The SP 2x target is reached for full-shard execution, not tile1536
(approximately 1.748x). Logical GPU NPROMA remains 32 in both cases.

Adopted tuning interface: `beed0da`; default compiler options remain
unchanged unless explicitly enabled. No physics or RNG changes were
adopted. Remaining validation limitations are the full-suite/ecCKD baseline
failures documented above; do not claim a clean complete regression suite.
No branch push has been performed. Preserve frozen builds/results for
subsequent experiments, and use GPU-only paired runs between milestones.
