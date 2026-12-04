# Recorded RRTMG+McICA milestone artifacts — Slurm job 35277613

Byte-exact generated namelists and the runner's `results.json` for the
confirmed full-node milestone of branch `nams-main-gpu-opt-1` (opt-in
`-DECRAD_NVHPC_SW_GPU_OPTIONS=cc80,maxregcount:128` GPU build). These are
**records of the runs that produced the published numbers**, not portable
inputs: see `RRTMG_MCICA_GPU_OPT_1.md` ("Reproducing the benchmark
results") for the full procedure and `test/ifs/benchmark_rrtmg_mcica_node.py`
for the generator that normally writes these files.

## Contents and measured medians (five groups, nine measured iterations)

| Case (`<case>.nam`) | SP ms | DP ms |
|---|---:|---:|
| `cpu-native-8` — CPU native McICA, NPROMA 8 | 159.381 | 404.342 |
| `cpu-native-32` — CPU native McICA, NPROMA 32 | 243.233 | 521.869 |
| `cpu-matched-32` — CPU McICA ACC (numerical reference only) | 355.287 | 722.089 |
| `gpu-tile-1536` — GPU logical32, execution tile1536 | 91.166 | 128.453 |
| `gpu-tile-8192` — GPU logical32, full4240 shard | 74.166 | 107.154 |

Speedups versus `cpu-native-8` at full shard: **2.149x SP**, **3.773x DP**.

## Provenance (also inside each `results.json`)

- Milestone source revision `beed0da` with a clean worktree, on this branch.
- Original benchmark input SHA-256
  `214b418cccfaac72b2f772eb7a8135ac8e8f8a2719fed96764d6caef51d5cb89`
  (16,960 columns, 12 aerosol types; not distributed in this repository).
  `input_sha256` `9357653f...` in `results.json` is the runner's cloned full
  input with materialized global `iseed` column seeds.
- Config template `test/ifs/benchmark_gpu.nam` SHA-256
  `64a961c7992ac35905142e03c6a1e2f1839f5ea902ce6b84d9767cb27e5d9521`.
- Executable and loaded-library SHA-256 sets are frozen before/after in
  `results.json`; GPU host cores `[32, 0, 96, 64]` from `nvidia-smi topo -m`.
- SP referenced frozen baseline job 35259345, DP job 35262991 (paths in the
  guide are recording-site local and not part of this package).

## Machine-specific and environment notes

- Every namelist's `directory_name` points at the recording checkout's
  `data` directory. When rerunning, generate fresh namelists with the
  harness (it sets this key itself) or edit it to a local absolute path.
- `nblocksize` is logical NPROMA and is 32 in every case, including GPU.
  Execution tile size is **not** in the namelist: the runner passes
  `--tiles 1536 8192`, which becomes `ECRAD_FULL_BATCH_SIZE=48` and `=256`
  (blocks of 32) with `ECRAD_ACC_RESIDENT_FIELDS=1`. The `gpu-tile-8192`
  case therefore executed 4240-column shards per GPU.
- GPU cases ran `ecrad_ifs_blocked_<prec>` from the candidate build; CPU
  cases ran the same-named binaries from the CPU baseline build.
