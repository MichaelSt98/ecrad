#!/bin/bash
# Full-node RRTMG+McICA ACC benchmark launcher; see RRTMG_MCICA_GPU_OPT_1.md.
# Runs benchmark_rrtmg_mcica_node.py, which requires 128 physical cores and
# four A100-class GPUs on one node and aborts otherwise.
#
# The first invocation per precision (no ECRAD_BENCH_REFERENCE) measures CPU
# native McICA plus ordinary and tiled GPU execution and freezes the reference
# matrix: cloned full input, four column shards and ordinary tile-0 outputs.
# Later invocations with ECRAD_BENCH_REFERENCE re-measure the CPU cases and
# compare every new GPU saved field exactly against the frozen reference.
#
# Configuration is by environment variables:
#   ECRAD_BENCH_PYTHON     Python with netCDF4 and numpy (default python3)
#   ECRAD_REPO             ecRad checkout (default: inferred from this script)
#   ECRAD_INPUT            Benchmark input NetCDF file (required)
#   ECRAD_GPU_BUILD        GPU build directory (required)
#   ECRAD_CPU_BUILD        CPU build directory (omit for GPU-only runs)
#   ECRAD_BENCH_REFERENCE  Frozen reference directory for candidate runs
#   ECRAD_PRECISION        sp or dp (default sp)
#   ECRAD_BENCH_TILES      Execution tiles in columns (default below)
#   ECRAD_BENCH_ITERATIONS Measured iterations (default 10)
#   ECRAD_BENCH_REPEATS    Independent process groups (default 5)
#   ECRAD_BENCH_OUT        Output directory (default: ./node-bench-<prec>-<id>)
#
# The #SBATCH settings record the resources used for the published numbers;
# adapt partition, qos and time to the target system.
#SBATCH --job-name=rrtmg-mcica-bench
#SBATCH --partition=gpu_debug
#SBATCH --qos=dg
#SBATCH --time=00:35:00
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=128
#SBATCH --hint=nomultithread
#SBATCH --gpus-per-task=4
#SBATCH --mem=0
set -e
module load prgenv/nvidia nvidia/24.5 netcdf4 python3 2>/dev/null || true
ulimit -s unlimited
export OMP_STACKSIZE=256M MP_STACK_SIZE=256M PYTHONDONTWRITEBYTECODE=1

: "${ECRAD_BENCH_OUT:=$PWD/node-bench-${ECRAD_PRECISION:-sp}-${SLURM_JOB_ID:-manual}}"
: "${ECRAD_REPO:=$(cd "$(dirname "$0")/../.." && pwd)}"
: "${ECRAD_BENCH_PYTHON:=python3}"
: "${ECRAD_PRECISION:=sp}"
: "${ECRAD_BENCH_ITERATIONS:=10}"
: "${ECRAD_BENCH_REPEATS:=5}"
: "${ECRAD_INPUT:?Set ECRAD_INPUT to the benchmark input NetCDF file}"
: "${ECRAD_GPU_BUILD:?Set ECRAD_GPU_BUILD to the GPU build directory}"
if [[ -z "${ECRAD_CPU_BUILD:-}" && -z "${ECRAD_BENCH_REFERENCE:-}" ]]; then
  echo "Set ECRAD_CPU_BUILD for a baseline run, or ECRAD_BENCH_REFERENCE for a GPU-only run" >&2
  exit 2
fi
if [[ -n "${ECRAD_BENCH_REFERENCE:-}" ]]; then
  : "${ECRAD_BENCH_TILES:=1536 8192}"
else
  : "${ECRAD_BENCH_TILES:=0 1024 1536 8192}"
fi

cd "$ECRAD_REPO"
hostname
nvidia-smi topo -m
if [[ -n "${SLURM_JOB_ID:-}" ]]; then
  scontrol show job "$SLURM_JOB_ID" || true
fi

args=(--precision "$ECRAD_PRECISION"
      --gpu "$ECRAD_GPU_BUILD/bin/ecrad_ifs_blocked_${ECRAD_PRECISION}"
      --input "$ECRAD_INPUT"
      --output "$ECRAD_BENCH_OUT"
      --iterations "$ECRAD_BENCH_ITERATIONS"
      --process-repeats "$ECRAD_BENCH_REPEATS"
      --tiles $ECRAD_BENCH_TILES)
if [[ -n "${ECRAD_CPU_BUILD:-}" ]]; then
  args+=(--cpu "$ECRAD_CPU_BUILD/bin/ecrad_ifs_blocked_${ECRAD_PRECISION}")
fi
if [[ -n "${ECRAD_BENCH_REFERENCE:-}" ]]; then
  args+=(--reference "$ECRAD_BENCH_REFERENCE")
fi
"$ECRAD_BENCH_PYTHON" test/ifs/benchmark_rrtmg_mcica_node.py "${args[@]}"
