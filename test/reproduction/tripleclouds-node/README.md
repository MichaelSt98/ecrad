# Recorded ecCKD+Tripleclouds milestone artifacts — Slurm job 34350429

Byte-exact generated namelists and the runner's `results.json` for the
latest confirmed full-node milestone of branch `ecckd-tripleclouds-gpu`
(pushed as `nams-main-gpu-ecckd-tclouds`). These are **records of the runs
that produced the published numbers**, not portable inputs. The runner is
`test/benchmark_tripleclouds_node.py`; the procedure, method and checks are
in [`../../TRIPLECLOUDS_NODE_BENCHMARK.md`](../../TRIPLECLOUDS_NODE_BENCHMARK.md)
and the working notes in `ECCKD_TRIPLECLOUDS_GPU_PORT.md`.

## MI350P OpenMP follow-up

The [MI350 OpenMP handover](../../../MI350_PORT_STATUS.md) records the
latest measured results, rocprof evidence, known regression failures,
and pending experiments. The A100 records below are unchanged.

For SP performance iterations, use `run_mi350_port.sh` with
`ECRAD_MI350_PRECISIONS=sp` and `-` for the DP CPU executable. Use
`ECRAD_MI350_TILES=8480` for a full-shard-only pass and set
`ECRAD_MI350_RESIDENT_REFERENCE` to the job 10333 result directory for
exact saved-field validation. The default runs both precisions at tiles
8192 and 8480. No hybrid results are needed.

## Contents and measured medians (five groups, nine measured iterations)

| Case (`<case>.nam`) | SP ms | DP ms |
|---|---:|---:|
| `cpu-nproma-8` — CPU, NPROMA 8 | 77.177 | 106.538 |
| `cpu-nproma-32` — CPU, NPROMA 32 | 97.718 | 143.020 |
| `gpu-nproma-32-tile-1536-resident` | 47.625 | 63.775 |
| `gpu-nproma-32-tile-8192-resident` — full4240 shard | 45.224 | 59.217 |

Speedups versus `cpu-nproma-8` at full shard: **1.707x SP**, **1.799x DP**.
The SP 2x target (38.589 ms) is not reached.

## Provenance (also inside each `results.json`)

- Milestone source revision `a40f59a0` **plus the then-uncommitted device
  cloud-flags changes** to `radiation/radiation_regions.F90`,
  `radiation_tripleclouds_lw_block.h` and
  `radiation_tripleclouds_sw_block.h` (`source_status` in `results.json`
  records the dirty state). Those exact changes are committed on this
  branch, so building the pushed branch reproduces the milestone code
  state. The runner requires instrumented drivers built with
  `-DECRAD_BENCHMARK` in `ECRAD_Fortran_FLAGS`; see the benchmark document
  for the full build recipe.
- Benchmark input SHA-256
  `214b418cccfaac72b2f772eb7a8135ac8e8f8a2719fed96764d6caef51d5cb89`
  (16,960 columns; not distributed in this repository — see
  [`README.md`](README.md) in this directory's parent for access notes).
- Executable and loaded-library SHA-256 sets are frozen before/after in
  `results.json`; all 128 physical cores recorded; GPU host cores
  `[32, 0, 96, 64]` from `nvidia-smi topo -m`.
- SP runs compared against the frozen GPU baseline
  `ecckd-tc-sp-node-34296645` (recording-site local path, recorded in
  `results.json` as `gpu_reference`).

## Machine-specific and environment notes

- Every namelist's `directory_name` points at the recording checkout's
  `data` directory. The runner only rewrites `nblocksize`, `nrepeat` and
  `nwarmup`, so when rerunning, pass a template with a local
  `directory_name` via `--config`.
- `nblocksize` is logical NPROMA and is 32 in every case, including GPU.
  Execution tile size is **not** in the namelist: the runner was invoked
  with `--tiles 1536 8192`, which becomes `ECRAD_FULL_BATCH_SIZE=48` and
  `=256` (blocks of 32) with `ECRAD_ACC_RESIDENT_FIELDS=1`. The
  `tile-8192` case therefore executed 4240-column shards per GPU.
