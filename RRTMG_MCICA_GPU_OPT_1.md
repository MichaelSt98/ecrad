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
